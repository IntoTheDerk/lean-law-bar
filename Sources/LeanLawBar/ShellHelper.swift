import Foundation

struct ShellResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var succeeded: Bool {
        !timedOut && exitCode == 0
    }
}

enum ShellHelper {
    static func enrichedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let preferredPaths = [
            "\(home)/.elan/bin",
            "\(home)/.local/bin",
            "\(home)/.antigravity/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? ""
        let parts = (preferredPaths + existing.split(separator: ":").map(String.init))
        var seen = Set<String>()
        let deduped = parts.filter { !$0.isEmpty && seen.insert($0).inserted }
        env["PATH"] = deduped.joined(separator: ":")
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }

    static func resolveExecutable(named name: String, overridePath: String = "") -> String? {
        let fm = FileManager.default
        let trimmed = overridePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                return expanded
            }
        }
        if name.contains("/") {
            let expanded = (name as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.elan/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "\(home)/.antigravity/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "/bin/\(name)"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }

        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let path = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: path) {
                    return path
                }
            }
        }
        return nil
    }

    static func run(
        executable: String,
        arguments: [String] = [],
        workingDirectory: String? = nil,
        timeoutSeconds: TimeInterval = 30,
        extraEnv: [String: String] = [:]
    ) async -> ShellResult {
        await Task.detached(priority: .utility) {
            runSync(
                executable: executable,
                arguments: arguments,
                workingDirectory: workingDirectory,
                timeoutSeconds: timeoutSeconds,
                extraEnv: extraEnv
            )
        }.value
    }

    static func runSync(
        executable: String,
        arguments: [String] = [],
        workingDirectory: String? = nil,
        timeoutSeconds: TimeInterval = 30,
        extraEnv: [String: String] = [:]
    ) -> ShellResult {
        guard let resolved = resolveExecutable(named: executable) else {
            return ShellResult(exitCode: 127, stdout: "", stderr: "Executable not found: \(executable)", timedOut: false)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: resolved)
        proc.arguments = arguments
        proc.environment = enrichedEnvironment(extra: extraEnv)
        if let workingDirectory {
            proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        final class DataBuffer: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
            func snapshot() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }

        let outBuf = DataBuffer()
        let errBuf = DataBuffer()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outBuf.append(outPipe.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBuf.append(errPipe.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        do {
            try proc.run()
        } catch {
            return ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var timedOut = false
        while proc.isRunning {
            if Date() >= deadline {
                timedOut = true
                proc.terminate()
                Thread.sleep(forTimeInterval: 0.3)
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        proc.waitUntilExit()
        ioGroup.wait()

        let outStr = String(data: outBuf.snapshot(), encoding: .utf8) ?? ""
        let errStr = String(data: errBuf.snapshot(), encoding: .utf8) ?? ""
        return ShellResult(exitCode: proc.terminationStatus, stdout: outStr, stderr: errStr, timedOut: timedOut)
    }

    static func openTerminalWithCommand(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        _ = runSync(executable: "/usr/bin/osascript", arguments: ["-e", script], timeoutSeconds: 10)
    }
}
