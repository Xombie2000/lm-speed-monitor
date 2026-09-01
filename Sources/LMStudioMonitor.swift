import Foundation
import Darwin

final class LMStudioMonitor: @unchecked Sendable {
    var onSample: ((GenerationSample) -> Void)?
    var onStatus: ((MonitorConnectionState) -> Void)?
    var onCLIPath: ((String?) -> Void)?
    var onModelName: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "com.lmspeedmonitor.stream", qos: .utility)
    private let modelQueue = DispatchQueue(label: "com.lmspeedmonitor.model", qos: .utility)
    private var process: Process?
    private var streamPipe: Pipe?
    private var streamBuffer = Data()
    private var fallbackLines: [String] = []
    private var fallbackWorkItem: DispatchWorkItem?
    private var reconnectBackoff = ReconnectBackoff()
    private var runToken = 0
    private var shouldRun = false
    private var cliPath: String?
    private var lastSignature: String?
    private var lastSignatureDate = Date.distantPast

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.shouldRun = true
            self.reconnectBackoff.reset()
            self.runToken += 1
            let token = self.runToken
            self.emitStatus(.discovering)
            self.resolveAndLaunch(token: token)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }

    func stopSynchronously() {
        queue.sync { stopOnQueue() }
    }

    private func stopOnQueue() {
        shouldRun = false
        runToken += 1
        fallbackWorkItem?.cancel()
        streamPipe?.fileHandleForReading.readabilityHandler = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        streamPipe = nil
        emitStatus(.stopped)
    }

    private func resolveAndLaunch(token: Int) {
        guard shouldRun, token == runToken else { return }
        let found = LMSCLIResolver.discover()
        cliPath = found
        emitCLIPath(found)
        guard let found else {
            emitStatus(.cliMissing)
            scheduleRediscovery(token: token)
            return
        }
        launchStream(at: found, token: token)
    }

    private func launchStream(at path: String, token: Int) {
        guard shouldRun, token == runToken else { return }
        emitStatus(.connecting)

        let newProcess = Process()
        let pipe = Pipe()
        newProcess.executableURL = URL(fileURLWithPath: path)
        newProcess.arguments = ["log", "stream", "--source", "model", "--filter", "output", "--stats", "--json"]
        newProcess.environment = Self.childEnvironment(cliPath: path)
        newProcess.standardOutput = pipe
        newProcess.standardError = pipe

        streamBuffer.removeAll(keepingCapacity: true)
        fallbackLines.removeAll(keepingCapacity: true)
        streamPipe = pipe
        process = newProcess

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { [weak self] in
                self?.consume(data: data, token: token)
            }
        }

        newProcess.terminationHandler = { [weak self, weak newProcess] process in
            self?.queue.async { [weak self, weak newProcess] in
                guard let self, let newProcess, self.process === newProcess else { return }
                self.streamPipe?.fileHandleForReading.readabilityHandler = nil
                self.process = nil
                self.streamPipe = nil
                self.handleExit(token: token, status: process.terminationStatus)
            }
        }

        do {
            try newProcess.run()
            emitStatus(.monitoring)
            scheduleStableConnectionReset(process: newProcess, token: token)
            scheduleModelQuery(token: token, after: 2)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            process = nil
            streamPipe = nil
            handleExit(token: token, status: -1)
        }
    }

    private func consume(data: Data, token: Int) {
        guard shouldRun, token == runToken else { return }
        streamBuffer.append(data)

        while let newline = streamBuffer.firstIndex(of: 0x0A) {
            let lineData = streamBuffer.prefix(upTo: newline)
            streamBuffer.removeSubrange(...newline)
            guard var line = String(data: lineData, encoding: .utf8) else { continue }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if let sample = LMStatsParser.parseJSONLine(line) {
                emit(sample: sample)
            } else {
                fallbackLines.append(line)
                if fallbackLines.count > 40 { fallbackLines.removeFirst(fallbackLines.count - 40) }
                scheduleFallbackParse(token: token)
            }
        }
    }

    private func scheduleFallbackParse(token: Int) {
        fallbackWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.shouldRun, token == self.runToken else { return }
            let block = self.fallbackLines.joined(separator: "\n")
            if let sample = LMStatsParser.parseTextBlock(block) {
                self.emit(sample: sample)
                self.fallbackLines.removeAll(keepingCapacity: true)
            }
        }
        fallbackWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func emit(sample: GenerationSample) {
        let speedSignature = String(format: "%.6f", sample.tokensPerSecond)
        let promptSignature = sample.promptTokens.map(String.init) ?? "-"
        let generatedSignature = sample.generatedTokens.map(String.init) ?? "-"
        let totalSignature = sample.totalTokens.map(String.init) ?? "-"
        let ttftSignature = sample.timeToFirstToken.map { String(format: "%.6f", $0) } ?? "-"
        let signatureParts: [String] = [
            speedSignature,
            promptSignature,
            generatedSignature,
            totalSignature,
            ttftSignature
        ]
        let signature = signatureParts.joined(separator: "|")
        let now = Date()
        guard signature != lastSignature || now.timeIntervalSince(lastSignatureDate) > 1 else { return }
        lastSignature = signature
        lastSignatureDate = now
        DispatchQueue.main.async { [weak self] in self?.onSample?(sample) }
    }

    private func handleExit(token: Int, status: Int32) {
        guard shouldRun, token == runToken else { return }
        let delay = reconnectBackoff.nextDelay()
        emitStatus(.reconnecting(delay))
        queue.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self] in
            guard let self, self.shouldRun, token == self.runToken else { return }
            if FileManager.default.isExecutableFile(atPath: self.cliPath ?? "") {
                self.launchStream(at: self.cliPath!, token: token)
            } else {
                self.resolveAndLaunch(token: token)
            }
        }
    }

    private func scheduleStableConnectionReset(process stableProcess: Process, token: Int) {
        queue.asyncAfter(deadline: .now() + .seconds(10)) { [weak self, weak stableProcess] in
            guard let self, let stableProcess,
                  self.shouldRun, token == self.runToken,
                  self.process === stableProcess, stableProcess.isRunning else { return }
            self.reconnectBackoff.reset()
        }
    }

    private func scheduleRediscovery(token: Int) {
        queue.asyncAfter(deadline: .now() + .seconds(30)) { [weak self] in
            guard let self, self.shouldRun, token == self.runToken else { return }
            self.resolveAndLaunch(token: token)
        }
    }

    private func scheduleModelQuery(token: Int, after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.shouldRun, token == self.runToken, let path = self.cliPath else { return }
            self.modelQueue.async { [weak self] in
                let name = Self.queryModel(cliPath: path)
                self?.queue.async { [weak self] in
                    guard let self, self.shouldRun, token == self.runToken else { return }
                    DispatchQueue.main.async { [weak self] in self?.onModelName?(name) }
                    self.scheduleModelQuery(token: token, after: 60)
                }
            }
        }
    }

    private static func queryModel(cliPath: String) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: cliPath)
        process.arguments = ["ps", "--json"]
        process.environment = childEnvironment(cliPath: cliPath)
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }

        let deadline = Date().addingTimeInterval(8)
        while process.isRunning && Date() < deadline { usleep(25_000) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        return LMStatsParser.modelName(fromProcessOutput: output)
    }

    private static func childEnvironment(cliPath: String) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let cliDirectory = URL(fileURLWithPath: cliPath).deletingLastPathComponent().path
        let base = environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if !base.split(separator: ":").map(String.init).contains(cliDirectory) {
            environment["PATH"] = "\(cliDirectory):\(base)"
        }
        environment["TERM"] = environment["TERM"] ?? "dumb"
        return environment
    }

    private func emitStatus(_ status: MonitorConnectionState) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(status) }
    }

    private func emitCLIPath(_ path: String?) {
        DispatchQueue.main.async { [weak self] in self?.onCLIPath?(path) }
    }
}
