import Foundation
import LeanLawBarCore

struct ActiveRunState: Identifiable, Sendable {
    let provider: ProviderID
    let assignment: WorkAssignment
    let startedAt: Date
    let logFilePath: String
    var lastOutputLine: String

    var id: ProviderID { provider }
}

final class ActiveProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func attach(_ process: Process) {
        lock.lock()
        self.process = process
        let wasCancelled = self.cancelled
        lock.unlock()
        if wasCancelled {
            terminateNow()
        }
    }

    func terminateNow() {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()
        guard let proc, proc.isRunning else { return }
        proc.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }
}

enum AgentRunner {
    static func prepareWorktree(
        repoDirectory: String,
        worktreesDirectory: URL,
        assignment: WorkAssignment,
        provider: ProviderID
    ) async -> Result<String, NSError> {
        let fm = FileManager.default
        if !fm.fileExists(atPath: worktreesDirectory.path) {
            do {
                try fm.createDirectory(at: worktreesDirectory, withIntermediateDirectories: true)
            } catch {
                return .failure(error as NSError)
            }
        }

        let fetchRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "fetch", "upstream"],
            timeoutSeconds: 60
        )
        if !fetchRes.succeeded {
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "fetch", "origin"],
                timeoutSeconds: 60
            )
        }

        let safeBranch = assignment.branchName.replacingOccurrences(of: "/", with: "-")
        let worktreeURL = worktreesDirectory.appendingPathComponent("\(provider.rawValue)-\(safeBranch)", isDirectory: true)

        if fm.fileExists(atPath: worktreeURL.path) {
            // Re-use clean worktree or verify it's a valid git worktree
            let checkRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", worktreeURL.path, "rev-parse", "--is-inside-work-tree"],
                timeoutSeconds: 10
            )
            if checkRes.succeeded {
                return .success(worktreeURL.path)
            }
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "worktree", "remove", "--force", worktreeURL.path],
                timeoutSeconds: 15
            )
        }

        let baseRef: String
        let upstreamCheck = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--verify", "upstream/main"],
            timeoutSeconds: 5
        )
        baseRef = upstreamCheck.succeeded ? "upstream/main" : "HEAD"

        let branchExists = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "show-ref", "--verify", "--quiet", "refs/heads/\(assignment.branchName)"],
            timeoutSeconds: 5
        )

        let wtArgs: [String]
        if branchExists.succeeded {
            wtArgs = ["-C", repoDirectory, "worktree", "add", worktreeURL.path, assignment.branchName]
        } else {
            wtArgs = ["-C", repoDirectory, "worktree", "add", "-b", assignment.branchName, worktreeURL.path, baseRef]
        }

        let addRes = await ShellHelper.run(executable: "git", arguments: wtArgs, timeoutSeconds: 30)
        if !addRes.succeeded {
            return .failure(NSError(
                domain: "LeanLawBar.AgentRunner",
                code: Int(addRes.exitCode),
                userInfo: [NSLocalizedDescriptionKey: addRes.stderr.isEmpty ? "git worktree add failed" : addRes.stderr]
            ))
        }

        // Link gitignored src-data into worktree so XML & cache.json are immediately available without re-downloading 340 MB
        let mainSrcData = URL(fileURLWithPath: repoDirectory).appendingPathComponent("src-data", isDirectory: true)
        let wtSrcData = worktreeURL.appendingPathComponent("src-data", isDirectory: true)
        if fm.fileExists(atPath: mainSrcData.path) && !fm.fileExists(atPath: wtSrcData.path) {
            try? fm.createSymbolicLink(at: wtSrcData, withDestinationURL: mainSrcData)
        }

        return .success(worktreeURL.path)
    }

    static func commandArguments(
        for provider: ProviderID,
        providerConfig: ProviderConfig,
        plan: ResolvedExecutionPlan,
        prompt: String,
        worktreePath: String
    ) -> [String] {
        switch provider {
        case .claude:
            var args = [
                "-p", prompt,
                "--permission-mode", providerConfig.permissionProfile == .auto ? "auto" : "acceptEdits",
                "--output-format", "text"
            ]
            if !plan.primaryModel.isEmpty {
                args.append(contentsOf: ["--model", plan.primaryModel])
            }
            if plan.primaryEffort != .default {
                args.append(contentsOf: ["--effort", plan.primaryEffort.rawValue])
            }
            if !plan.fallbackModel.isEmpty {
                args.append(contentsOf: ["--fallback-model", plan.fallbackModel])
            }
            if let agentsJSON = plan.claudeAgentsJSON, !agentsJSON.isEmpty {
                args.append(contentsOf: ["--agents", agentsJSON])
            }
            return args

        case .gemini:
            var args = [
                "-p", prompt,
                "--mode", providerConfig.permissionProfile == .auto ? "auto" : "accept-edits",
                "--output-format", "text"
            ]
            if !plan.primaryModel.isEmpty {
                args.append(contentsOf: ["--model", plan.primaryModel])
            }
            if plan.primaryEffort != .default {
                args.append(contentsOf: ["--effort", plan.primaryEffort.rawValue])
            }
            return args

        case .codex:
            var args = ["exec", "-C", worktreePath, "--full-auto"]
            if !plan.primaryModel.isEmpty {
                args.append(contentsOf: ["-m", plan.primaryModel])
            }
            if plan.primaryEffort != .default {
                args.append(contentsOf: ["-c", "model_reasoning_effort=\"\(plan.primaryEffort.rawValue)\""])
            }
            args.append(prompt)
            return args
        }
    }

    static func executeHeadless(
        provider: ProviderID,
        providerConfig: ProviderConfig,
        plan: ResolvedExecutionPlan,
        worktreePath: String,
        prompt: String,
        logURL: URL,
        handle: ActiveProcessHandle,
        onLine: @escaping @Sendable (String) -> Void
    ) async -> (succeeded: Bool, summary: String) {
        guard let exePath = ShellHelper.resolveExecutable(
            named: provider.defaultExecutableName,
            overridePath: providerConfig.cliPathOverride
        ) else {
            return (false, "\(provider.displayName) CLI not found")
        }

        let args = commandArguments(
            for: provider,
            providerConfig: providerConfig,
            plan: plan,
            prompt: prompt,
            worktreePath: worktreePath
        )

        return await Task.detached(priority: .utility) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            let logHandle = try? FileHandle(forWritingTo: logURL)
            defer { try? logHandle?.close() }

            let header = "=== LeanLawBar Run (\(provider.displayName) · \(plan.shortBadgeLabel)) @ \(ISO8601DateFormatter().string(from: Date())) ===\nWorktree: \(worktreePath)\n\n"
            if let hd = header.data(using: .utf8) {
                logHandle?.write(hd)
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: exePath)
            proc.arguments = args
            proc.currentDirectoryURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            proc.environment = ShellHelper.enrichedEnvironment()
            proc.standardInput = FileHandle.nullDevice

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            final class TailTracker: @unchecked Sendable {
                private let lock = NSLock()
                private var lastLines: [String] = []
                func append(data: Data, logHandle: FileHandle?, onLine: @Sendable (String) -> Void) {
                    lock.lock()
                    logHandle?.write(data)
                    if let s = String(data: data, encoding: .utf8) {
                        for line in s.split(separator: "\n", omittingEmptySubsequences: true) {
                            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                lastLines.append(clean)
                                if lastLines.count > 12 {
                                    lastLines.removeFirst(lastLines.count - 12)
                                }
                                onLine(clean)
                            }
                        }
                    }
                    lock.unlock()
                }
                func summary(exitCode: Int32) -> String {
                    lock.lock()
                    defer { lock.unlock() }
                    let tail = lastLines.last ?? (exitCode == 0 ? "Completed" : "Exited with status \(exitCode)")
                    return String(tail.prefix(160))
                }
            }

            let tracker = TailTracker()
            outPipe.fileHandleForReading.readabilityHandler = { fh in
                let chunk = fh.availableData
                if !chunk.isEmpty {
                    tracker.append(data: chunk, logHandle: logHandle, onLine: onLine)
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { fh in
                let chunk = fh.availableData
                if !chunk.isEmpty {
                    tracker.append(data: chunk, logHandle: logHandle, onLine: onLine)
                }
            }

            do {
                try proc.run()
                handle.attach(proc)
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                return (false, error.localizedDescription)
            }

            proc.waitUntilExit()
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil

            let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
            if !remOut.isEmpty {
                tracker.append(data: remOut, logHandle: logHandle, onLine: onLine)
            }
            let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
            if !remErr.isEmpty {
                tracker.append(data: remErr, logHandle: logHandle, onLine: onLine)
            }

            let ok = proc.terminationStatus == 0
            return (ok, tracker.summary(exitCode: proc.terminationStatus))
        }.value
    }
}
