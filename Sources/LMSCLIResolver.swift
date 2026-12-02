import Foundation
import Darwin

enum LMSCLIResolver {
    static func discover() -> String? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates: [String] = [
            "\(home)/.lmstudio/bin/lms",
            "/Applications/Bionic.app/Contents/Resources/app/.webpack-bionic/lms",
            "/Applications/Bionic.app/Contents/MacOS/lms",
            "/Applications/Bionic.app/Contents/Resources/lms",
            "/Applications/LM Studio.app/Contents/Resources/app/.webpack-bionic/lms",
            "/opt/homebrew/bin/lms",
            "/usr/local/bin/lms",
            "/usr/bin/lms"
        ]

        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates.append(contentsOf: path.split(separator: ":").map { "\($0)/lms" })
        }

        if let shellResult = findUsingLoginShell() {
            candidates.append(shellResult)
        }

        return firstExecutable(in: candidates, isExecutable: fileManager.isExecutableFile(atPath:))
    }

    static func firstExecutable(
        in candidates: [String],
        isExecutable: (String) -> Bool
    ) -> String? {
        var seen = Set<String>()
        for candidate in candidates {
            let expanded = NSString(string: candidate).expandingTildeInPath
            let canonical = URL(fileURLWithPath: expanded).standardizedFileURL.path
            guard seen.insert(canonical).inserted else { continue }
            if isExecutable(canonical) { return canonical }
        }
        return nil
    }

    private static func findUsingLoginShell() -> String? {
        let shell = userShellPath()
        guard FileManager.default.isExecutableFile(atPath: shell) else { return nil }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lic", "command -v lms"]
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else { return nil }
        return output.split(whereSeparator: \Character.isNewline).first.map(String.init)
    }

    private static func userShellPath() -> String {
        guard let record = getpwuid(getuid()), let shell = record.pointee.pw_shell else {
            return "/bin/zsh"
        }
        let path = String(cString: shell)
        return path.isEmpty ? "/bin/zsh" : path
    }
}
