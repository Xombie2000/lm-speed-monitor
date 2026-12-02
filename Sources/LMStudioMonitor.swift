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
    private var noOutputCount = 0
    private var fallbackAttempted = false
    private var logFileMonitor: BionicLogFileMonitor?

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
        stopLogFileMonitorFallback()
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
        // Try the primary command first; if Bionic 1.2.3 doesn't emit with --filter output,
        // the fallback mechanism will try alternatives.
        newProcess.arguments = ["log", "stream", "--source", "model", "--filter", "output", "--stats", "--json"]
        newProcess.executableURL = URL(fileURLWithPath: path)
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
            // Schedule fallback check: if no output after 8 seconds, try alternative commands
            scheduleFallbackCheck(process: newProcess, token: token)
            // Also start Bionic log file monitor as a parallel fallback
            // It will provide stats if lms log stream produces nothing
            startLogFileMonitorFallback(token: token)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            process = nil
            streamPipe = nil
            handleExit(token: token, status: -1)
        }
    }

    /// After 8 seconds of no output, try alternative log stream commands
    /// (Bionic 1.2.3 doesn't emit with --filter output)
    private func scheduleFallbackCheck(process fallbackProcess: Process, token: Int) {
        queue.asyncAfter(deadline: .now() + .seconds(8)) { [weak self, weak fallbackProcess] in
            guard let self, let fallbackProcess,
                  self.shouldRun, token == self.runToken,
                  self.process === fallbackProcess, fallbackProcess.isRunning else { return }

            // Check if we've received any output
            if self.streamBuffer.isEmpty && self.fallbackLines.isEmpty && !self.fallbackAttempted {
                self.fallbackAttempted = true
                self.queue.async { [weak self] in
                    self?.tryFallbackCommands(token: token)
                }
            }
        }
    }

    /// Try alternative log stream commands if the primary one produced no output
    private func tryFallbackCommands(token: Int) {
        guard let _ = self.cliPath else { return }

        // Try without --filter output
        queue.asyncAfter(deadline: .now() + .seconds(2)) { [weak self] in
            guard let self, self.shouldRun, token == self.runToken, let path = self.cliPath else { return }
            let newProcess = Process()
            let pipe = Pipe()
            newProcess.arguments = ["log", "stream", "--source", "model", "--stats", "--json"]
            newProcess.executableURL = URL(fileURLWithPath: path)
            newProcess.environment = Self.childEnvironment(cliPath: path)
            newProcess.standardOutput = pipe
            newProcess.standardError = pipe

            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                self?.queue.async { [weak self] in
                    self?.consumeFallbackData(data: data, token: token)
                }
            }

            newProcess.terminationHandler = { [weak self] _ in
                // If this also produces no output, try runtime logs
                self?.queue.async { [weak self] in
                    self?.tryRuntimeLogs(token: token)
                }
            }

            do {
                try newProcess.run()
            } catch {
                self.tryRuntimeLogs(token: token)
            }
        }
    }

    private func consumeFallbackData(data: Data, token: Int) {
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

    /// Try lms log stream --source runtime as a last resort
    private func tryRuntimeLogs(token: Int) {
        guard let cliPath, shouldRun, token == runToken else { return }
        let path = cliPath
        let newProcess = Process()
        let pipe = Pipe()
        newProcess.arguments = ["log", "stream", "--source", "runtime"]
        newProcess.executableURL = URL(fileURLWithPath: path)
        newProcess.environment = Self.childEnvironment(cliPath: path)
        newProcess.standardOutput = pipe
        newProcess.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { [weak self] in
                self?.consumeRuntimeData(data: data, token: token)
            }
        }

        newProcess.terminationHandler = { [weak self] _ in
            // All fallbacks exhausted - the log file monitor will continue to provide stats
            self?.queue.async { [weak self] in
                self?.fallbackAttempted = false // Reset for next cycle
            }
        }

        do {
            try newProcess.run()
        } catch {
            fallbackAttempted = false
        }
    }

    private func consumeRuntimeData(data: Data, token: Int) {
        guard shouldRun, token == runToken else { return }
        streamBuffer.append(data)

        while let newline = streamBuffer.firstIndex(of: 0x0A) {
            let lineData = streamBuffer.prefix(upTo: newline)
            streamBuffer.removeSubrange(...newline)
            guard var line = String(data: lineData, encoding: .utf8) else { continue }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Try to parse as JSON first
            if let sample = LMStatsParser.parseJSONLine(line) {
                emit(sample: sample)
            } else {
                // Try to extract prediction stats from runtime logs
                if let sample = LMStatsParser.parseRuntimeLogLine(line) {
                    emit(sample: sample)
                }
            }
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
                // If we got output from lms log stream, stop the log file monitor
                stopLogFileMonitorFallback()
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
        guard shouldRun, token == self.runToken else { return }
        // Stop the log file monitor when the main process exits
        stopLogFileMonitorFallback()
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
    
    /// Start the Bionic log file monitor as a fallback data source.
    /// This is used when `lms log stream` doesn't produce any output (Bionic 1.2.3+).
    private func startLogFileMonitorFallback(token: Int) {
        guard shouldRun, token == self.runToken else { return }
        
        let monitor = BionicLogFileMonitor()
        monitor.onSample = { [weak self] sample in
            self?.emit(sample: sample)
        }
        monitor.start()
        logFileMonitor = monitor
    }
    
    /// Stop the Bionic log file monitor fallback.
    private func stopLogFileMonitorFallback() {
        logFileMonitor?.stop()
        logFileMonitor = nil
    }
}

/// Monitors the Bionic server log file for generation events.
/// This is the primary data source for Bionic 1.2.3+ where `lms log stream` doesn't emit stats.
final class BionicLogFileMonitor: @unchecked Sendable {
    var onSample: ((GenerationSample) -> Void)?
    private let queue = DispatchQueue(label: "com.lmspeedmonitorlogfile", qos: .utility)
    private var fileHandle: FileHandle?
    private var logFilePath: String = ""
    private var runToken = 0
    private var shouldRun = false
    private var lastOffset: UInt64 = 0
    private var lastParsedLines: [String] = []
    private var pendingPrompt100Timestamp: Date?
    private var pendingModelName: String?
    private var pendingCompletionTokens: Int = 0
    private var pendingPromptTokens: Int?
    
    /// Discover the current Bionic server log file.
    static func discoverLogFilePath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let logDir = "\(home)/.lmstudio/apps/bionic/server-logs"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: logDir) else { return nil }
        
        // Find the latest directory (YYYY-MM format)
        let directories = files.filter { $0.count == 7 && $0.contains("-") }
        guard let latestDir = directories.sorted().last else { return nil }
        
        let dirPath = "\(logDir)/\(latestDir)"
        guard let logFiles = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else { return nil }
        
        // Find the latest log file (YYYY-MM-DD.N.log)
        let logFile = logFiles.sorted().last
        guard let logFile else { return nil }
        
        return "\(dirPath)/\(logFile)"
    }
    
    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.shouldRun = true
            self.runToken += 1
            self.setupAndStart(token: self.runToken)
        }
    }
    
    func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }
    
    private func stopOnQueue() {
        shouldRun = false
        runToken += 1
        fileHandle?.closeFile()
        fileHandle = nil
    }
    
    private func setupAndStart(token: Int) {
        guard shouldRun, token == self.runToken else { return }
        
        // Discover log file
        guard let logPath = Self.discoverLogFilePath() else {
            return
        }
        logFilePath = logPath
        
        // Open file handle
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: logPath)) else {
            return
        }
        
        fileHandle = handle
        lastOffset = 0
        lastParsedLines.removeAll()
        pendingPrompt100Timestamp = nil
        pendingModelName = nil
        pendingCompletionTokens = 0
        pendingPromptTokens = nil
        
        // Read existing content
        let allData = handle.readDataToEndOfFile()
        if let content = String(data: allData, encoding: .utf8) {
            self.processNewContent(content, token: token)
        }
        lastOffset = 0
        
        // Start monitoring
        scheduleRead(token: token)
    }
    
    private func scheduleRead(token: Int) {
        guard shouldRun, token == self.runToken else { return }
        queue.asyncAfter(deadline: .now() + .milliseconds(2000)) { [weak self] in
            self?.readAndProcess(token: token)
        }
    }
    
    private func readAndProcess(token: Int) {
        guard shouldRun, token == self.runToken, let handle = fileHandle else { return }
        
        // Read available data
        let data = handle.readData(ofLength: 65536)
        guard let content = String(data: data, encoding: .utf8), !content.isEmpty else {
            scheduleRead(token: token)
            return
        }
        
        processNewContent(content, token: token)
        scheduleRead(token: token)
    }
    
    private func processNewContent(_ content: String, token: Int) {
        guard shouldRun, token == self.runToken else { return }
        
        let lines = content.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            
            // Check for "Prompt processing progress: 100.0%" - marks start of generation
            if trimmed.contains("Prompt processing progress: 100.0%") {
                pendingPrompt100Timestamp = Date()
                // Extract model name from the line
                do {
                    let regex = try NSRegularExpression(pattern: "\\]\\[([^\\]]+)\\]")
                    let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
                    if let match = regex.firstMatch(in: trimmed, options: [], range: range) {
                        if let modelRange = Range(match.range(at: 1), in: trimmed) {
                            pendingModelName = String(trimmed[modelRange])
                        }
                    }
                } catch {}
                continue
            }
            
            // Check for "Generated prediction:" - marks end of generation
            if trimmed.contains("Generated prediction:") {
                if let sample = LMStatsParser.parseServerLogPrediction(trimmed) {
                    // Calculate actual tokens/sec using the timestamp from "Prompt processing progress: 100.0%"
                    var tokensPerSecond = sample.tokensPerSecond
                    if let completionTokens = sample.generatedTokens, completionTokens > 0 {
                        if let prompt100Time = pendingPrompt100Timestamp {
                            let duration = Date().timeIntervalSince(prompt100Time)
                            if duration > 0 {
                                tokensPerSecond = Double(completionTokens) / duration
                            }
                        }
                    }
                    
                    let finalSample = GenerationSample(
                        timestamp: Date(),
                        tokensPerSecond: tokensPerSecond.isFinite ? tokensPerSecond : 0,
                        promptTokens: sample.promptTokens,
                        generatedTokens: sample.generatedTokens,
                        totalTokens: sample.totalTokens,
                        timeToFirstToken: sample.timeToFirstToken,
                        modelName: sample.modelName
                    )
                    
                    // Emit the sample
                    DispatchQueue.main.async { [weak self] in
                        self?.onSample?(finalSample)
                    }
                }
                // Reset pending state
                pendingPrompt100Timestamp = nil
                pendingModelName = nil
                pendingCompletionTokens = 0
                pendingPromptTokens = nil
                continue
            }
            
            // Track prompt tokens from usage lines (for multi-line JSON)
            if let tokens = extractTokensFromLine(trimmed) {
                pendingPromptTokens = tokens.prompt
                pendingCompletionTokens = tokens.completion
            }
        }
    }
    
    private struct TokenCounts {
        let prompt: Int
        let completion: Int
    }
    
    private func extractTokensFromLine(_ line: String) -> TokenCounts? {
        var prompt: Int = 0
        var completion: Int = 0
        
        do {
            let regex = try NSRegularExpression(pattern: #"\"?prompt_tokens\"?\s*:\s*([0-9]+)"#)
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let numRange = Range(match.range(at: 1), in: line) {
                    prompt = Int(String(line[numRange])) ?? 0
                }
            }
        } catch {}
        
        do {
            let regex = try NSRegularExpression(pattern: #"\"?completion_tokens\"?\s*:\s*([0-9]+)"#)
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, options: [], range: range) {
                if let numRange = Range(match.range(at: 1), in: line) {
                    completion = Int(String(line[numRange])) ?? 0
                }
            }
        } catch {}
        
        if prompt > 0 || completion > 0 {
            return TokenCounts(prompt: prompt, completion: completion)
        }
        return nil
    }
}
