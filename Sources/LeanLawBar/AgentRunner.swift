import Foundation
import LeanLawBarCore

struct ActiveRunState: Identifiable, Sendable {
    let id: UUID
    let provider: ProviderID
    let assignment: WorkAssignment
    let startedAt: Date
    let logFilePath: String
    var lastOutputLine: String

    init(
        id: UUID = UUID(),
        provider: ProviderID,
        assignment: WorkAssignment,
        startedAt: Date,
        logFilePath: String,
        lastOutputLine: String
    ) {
        self.id = id
        self.provider = provider
        self.assignment = assignment
        self.startedAt = startedAt
        self.logFilePath = logFilePath
        self.lastOutputLine = lastOutputLine
    }
}

struct HeadlessExecutionResult: Sendable {
    let succeeded: Bool
    let summary: String
    let timedOut: Bool
    let cancelledByUser: Bool
    let exitCode: Int32
    let recentLines: [String]
}

final class ActiveProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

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
        provider: ProviderID,
        occupiedWorktreePaths: Set<String> = []
    ) async -> Result<String, NSError> {
        let fm = FileManager.default
        if !fm.fileExists(atPath: worktreesDirectory.path) {
            do {
                try fm.createDirectory(at: worktreesDirectory, withIntermediateDirectories: true)
            } catch {
                return .failure(error as NSError)
            }
        }

        // Route non-federal targets (e.g. lean-ontario-law, lean-alberta-law) into a clean sibling clone
        var effectiveRepoDir = repoDirectory
        let repoSlug = assignment.targetRepoSlug
        if repoSlug != "richardsondx/lean-canadian-law" {
            let repoShort = repoSlug.split(separator: "/").last.map(String.init) ?? "sibling-repo"
            let reposRoot = worktreesDirectory.appendingPathComponent("repos", isDirectory: true)
            let siblingDir = reposRoot.appendingPathComponent(repoShort, isDirectory: true)
            try? fm.createDirectory(at: reposRoot, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: siblingDir.appendingPathComponent(".git").path) {
                let cloneRes = await ShellHelper.run(
                    executable: "gh",
                    arguments: ["repo", "clone", repoSlug, siblingDir.path],
                    timeoutSeconds: 120
                )
                if !cloneRes.succeeded {
                    return .failure(NSError(
                        domain: "LeanLawBar.AgentRunner",
                        code: Int(cloneRes.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: "Could not clone \(repoSlug): \(cloneRes.stderr.prefix(120))"]
                    ))
                }
            } else {
                _ = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", siblingDir.path, "fetch", "origin"],
                    timeoutSeconds: 60
                )
            }
            effectiveRepoDir = siblingDir.path
        }

        let fetchRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", effectiveRepoDir, "fetch", "upstream"],
            timeoutSeconds: 60
        )
        if !fetchRes.succeeded || assignment.kind == .prFeedback {
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "fetch", "origin"],
                timeoutSeconds: 60
            )
        }

        let safeBranch = assignment.branchName.replacingOccurrences(of: "/", with: "-")

        // If another idle worktree already owns this exact branch (e.g., interrupted run for pickup), reuse it
        let porcelainRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", effectiveRepoDir, "worktree", "list", "--porcelain"],
            timeoutSeconds: 10
        )
        if porcelainRes.succeeded,
           let reusablePath = RelayHandoff.parseExistingWorktreeBranchPath(
               porcelainOutput: porcelainRes.stdout,
               branchName: assignment.branchName,
               insideDirectory: worktreesDirectory.path
           ),
           !occupiedWorktreePaths.contains(reusablePath),
           fm.fileExists(atPath: reusablePath) {
            return .success(reusablePath)
        }

        let candidateURL = worktreesDirectory.appendingPathComponent("\(provider.rawValue)-\(safeBranch)", isDirectory: true)
        let worktreeURL: URL
        let effectiveBranchName: String
        if occupiedWorktreePaths.contains(candidateURL.path) {
            let suffix = String(UUID().uuidString.prefix(6).lowercased())
            worktreeURL = worktreesDirectory.appendingPathComponent("\(provider.rawValue)-\(safeBranch)-\(suffix)", isDirectory: true)
            effectiveBranchName = "\(assignment.branchName)-\(suffix)"
        } else {
            worktreeURL = candidateURL
            effectiveBranchName = assignment.branchName
        }

        if fm.fileExists(atPath: worktreeURL.path) && !occupiedWorktreePaths.contains(worktreeURL.path) {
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
                arguments: ["-C", effectiveRepoDir, "worktree", "remove", "--force", worktreeURL.path],
                timeoutSeconds: 15
            )
        }

        let baseRef: String
        if assignment.kind == .prFeedback, let headRef = assignment.existingHeadRef, !headRef.isEmpty {
            let originRef = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "rev-parse", "--verify", "origin/\(headRef)"],
                timeoutSeconds: 5
            )
            if originRef.succeeded {
                baseRef = "origin/\(headRef)"
            } else {
                let upstreamRef = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", effectiveRepoDir, "rev-parse", "--verify", "upstream/\(headRef)"],
                    timeoutSeconds: 5
                )
                baseRef = upstreamRef.succeeded ? "upstream/\(headRef)" : "HEAD"
            }
        } else {
            let upstreamCheck = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "rev-parse", "--verify", "upstream/main"],
                timeoutSeconds: 5
            )
            baseRef = upstreamCheck.succeeded ? "upstream/main" : "HEAD"
        }

        let branchExists = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", effectiveRepoDir, "show-ref", "--verify", "--quiet", "refs/heads/\(effectiveBranchName)"],
            timeoutSeconds: 5
        )

        let wtArgs: [String]
        if branchExists.succeeded {
            wtArgs = ["-C", effectiveRepoDir, "worktree", "add", worktreeURL.path, effectiveBranchName]
        } else {
            wtArgs = ["-C", effectiveRepoDir, "worktree", "add", "-b", effectiveBranchName, worktreeURL.path, baseRef]
        }

        let addRes = await ShellHelper.run(executable: "git", arguments: wtArgs, timeoutSeconds: 30)
        if !addRes.succeeded {
            return .failure(NSError(
                domain: "LeanLawBar.AgentRunner",
                code: Int(addRes.exitCode),
                userInfo: [NSLocalizedDescriptionKey: addRes.stderr.isEmpty ? "git worktree add failed" : addRes.stderr]
            ))
        }

        // Link gitignored src-data into federal worktree so XML & cache.json are immediately available without re-downloading 340 MB
        if repoSlug == "richardsondx/lean-canadian-law" {
            let mainSrcData = URL(fileURLWithPath: effectiveRepoDir).appendingPathComponent("src-data", isDirectory: true)
            let wtSrcData = worktreeURL.appendingPathComponent("src-data", isDirectory: true)
            if fm.fileExists(atPath: mainSrcData.path) && !fm.fileExists(atPath: wtSrcData.path) {
                try? fm.createSymbolicLink(at: wtSrcData, withDestinationURL: mainSrcData)
            }
        }

        // Carry over matching Stage-1/Stage-2 drafts from ~/.claude/burn non-destructively
        let burnDrafts = UsageTelemetry.defaultClaudeBurnDir()
            .appendingPathComponent("work/lean-canadian-law/docs/drafts", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(at: burnDrafts, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            let matching = files.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(assignment.blockID) }
            if !matching.isEmpty {
                let wtDrafts = worktreeURL.appendingPathComponent("docs/drafts", isDirectory: true)
                try? fm.createDirectory(at: wtDrafts, withIntermediateDirectories: true)
                for src in matching {
                    let dst = wtDrafts.appendingPathComponent(src.lastPathComponent, isDirectory: false)
                    if !fm.fileExists(atPath: dst.path) {
                        try? fm.copyItem(at: src, to: dst)
                    }
                }
            }
        }

        return .success(worktreeURL.path)
    }

    static func adoptBurnWork(
        intoRepoDirectory repoDirectory: String,
        burnRepoDirectory: URL = UsageTelemetry.defaultClaudeBurnDir().appendingPathComponent("work/lean-canadian-law", isDirectory: true)
    ) async -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repoDirectory), fm.fileExists(atPath: burnRepoDirectory.path) else {
            return []
        }
        var imported: [String] = []

        // 1. Non-destructively copy draft markdown/files into <repo>/docs/drafts/
        let burnDrafts = burnRepoDirectory.appendingPathComponent("docs/drafts", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(
            at: burnDrafts,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            let dstDrafts = URL(fileURLWithPath: repoDirectory, isDirectory: true)
                .appendingPathComponent("docs/drafts", isDirectory: true)
            for src in files {
                guard (try? src.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                try? fm.createDirectory(at: dstDrafts, withIntermediateDirectories: true)
                let dst = dstDrafts.appendingPathComponent(src.lastPathComponent, isDirectory: false)
                if !fm.fileExists(atPath: dst.path) {
                    if (try? fm.copyItem(at: src, to: dst)) != nil {
                        imported.append("Copied draft \(src.lastPathComponent)")
                    }
                }
            }
        }

        // 2. Fetch non-main burn branches that have commits ahead of main into refs/heads/burn-import/*
        let branchesRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", burnRepoDirectory.path, "branch", "--format=%(refname:short)"],
            timeoutSeconds: 10
        )
        if branchesRes.succeeded {
            let branches = branchesRes.stdout
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "main" && !$0.hasPrefix("burn-import/") }

            for branch in branches {
                let aheadRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", burnRepoDirectory.path, "rev-list", "--count", "main..\(branch)"],
                    timeoutSeconds: 10
                )
                let ahead = Int(aheadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                guard ahead > 0 else { continue }

                let safeBranch = branch.replacingOccurrences(of: " ", with: "-")
                let targetRef = "refs/heads/burn-import/\(safeBranch)"
                let fetchRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", repoDirectory, "fetch", burnRepoDirectory.path, "\(branch):\(targetRef)"],
                    timeoutSeconds: 20
                )
                if fetchRes.succeeded {
                    imported.append("Imported branch burn-import/\(safeBranch) (+\(ahead) commit\(ahead == 1 ? "" : "s"))")
                }
            }
        }

        return imported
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
        maxRunMinutes: Int = 45,
        handle: ActiveProcessHandle,
        onLine: @escaping @Sendable (String) -> Void
    ) async -> HeadlessExecutionResult {
        guard let exePath = ShellHelper.resolveExecutable(
            named: provider.defaultExecutableName,
            overridePath: providerConfig.cliPathOverride
        ) else {
            return HeadlessExecutionResult(
                succeeded: false,
                summary: "\(provider.displayName) CLI not found",
                timedOut: false,
                cancelledByUser: false,
                exitCode: 127,
                recentLines: []
            )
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
                                if lastLines.count > 25 {
                                    lastLines.removeFirst(lastLines.count - 25)
                                }
                                onLine(clean)
                            }
                        }
                    }
                    lock.unlock()
                }
                func snapshot() -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    return lastLines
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
                return HeadlessExecutionResult(
                    succeeded: false,
                    summary: error.localizedDescription,
                    timedOut: false,
                    cancelledByUser: handle.isCancelled,
                    exitCode: -1,
                    recentLines: []
                )
            }

            final class TimeoutState: @unchecked Sendable {
                private let lock = NSLock()
                private var value = false
                func markTimedOut() {
                    lock.lock()
                    value = true
                    lock.unlock()
                }
                func isTimedOut() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    return value
                }
            }

            let timeoutState = TimeoutState()
            let deadline = Date().addingTimeInterval(TimeInterval(max(1, maxRunMinutes) * 60))
            let watchdog = DispatchWorkItem {
                while proc.isRunning {
                    if Date() >= deadline {
                        timeoutState.markTimedOut()
                        proc.terminate()
                        Thread.sleep(forTimeInterval: 0.5)
                        if proc.isRunning {
                            kill(proc.processIdentifier, SIGKILL)
                        }
                        break
                    }
                    Thread.sleep(forTimeInterval: 1.0)
                }
            }
            DispatchQueue.global(qos: .utility).async(execute: watchdog)

            proc.waitUntilExit()
            watchdog.cancel()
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

            let recent = tracker.snapshot()
            if handle.isCancelled {
                return HeadlessExecutionResult(
                    succeeded: false,
                    summary: "Stopped by user",
                    timedOut: false,
                    cancelledByUser: true,
                    exitCode: proc.terminationStatus,
                    recentLines: recent
                )
            }
            if timeoutState.isTimedOut() {
                return HeadlessExecutionResult(
                    succeeded: false,
                    summary: "Timed out after \(maxRunMinutes)m",
                    timedOut: true,
                    cancelledByUser: false,
                    exitCode: proc.terminationStatus,
                    recentLines: recent
                )
            }

            let ok = proc.terminationStatus == 0
            return HeadlessExecutionResult(
                succeeded: ok,
                summary: tracker.summary(exitCode: proc.terminationStatus),
                timedOut: false,
                cancelledByUser: false,
                exitCode: proc.terminationStatus,
                recentLines: recent
            )
        }.value
    }

    static func inspectWorktreeCheckpoint(worktreePath: String) async -> (
        hasProgress: Bool,
        statusShort: String,
        diffStat: String,
        aheadCommits: String
    ) {
        let statusRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "status", "--short"],
            timeoutSeconds: 10
        )
        let statusText = statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let diffRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "diff", "--stat"],
            timeoutSeconds: 10
        )
        let diffText = diffRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        var aheadText = ""
        for baseRef in ["upstream/main", "origin/main", "main"] {
            let logRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", worktreePath, "log", "--oneline", "-n", "8", "\(baseRef)..HEAD"],
                timeoutSeconds: 10
            )
            if logRes.succeeded {
                aheadText = logRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        let hasProgress = !statusText.isEmpty || !aheadText.isEmpty
        return (hasProgress, statusText, diffText, aheadText)
    }

    static func writeHandoffFile(markdown: String, inWorktree worktreePath: String) async {
        let excludeRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "rev-parse", "--git-path", "info/exclude"],
            timeoutSeconds: 5
        )
        if excludeRes.succeeded {
            let rel = excludeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rel.isEmpty {
                let excludeURL = rel.hasPrefix("/")
                    ? URL(fileURLWithPath: rel, isDirectory: false)
                    : URL(fileURLWithPath: worktreePath, isDirectory: true).appendingPathComponent(rel, isDirectory: false)
                try? FileManager.default.createDirectory(at: excludeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let existing = (try? String(contentsOf: excludeURL, encoding: .utf8)) ?? ""
                if !existing.contains(RelayHandoff.handoffFileName) {
                    let prefix = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
                    let updated = existing + prefix + RelayHandoff.handoffFileName + "\n"
                    try? updated.write(to: excludeURL, atomically: true, encoding: .utf8)
                }
            }
        }
        let handoffURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent(RelayHandoff.handoffFileName, isDirectory: false)
        try? markdown.write(to: handoffURL, atomically: true, encoding: .utf8)
    }

    static func readExistingHandoffFile(inWorktree worktreePath: String) -> String? {
        let handoffURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent(RelayHandoff.handoffFileName, isDirectory: false)
        return try? String(contentsOf: handoffURL, encoding: .utf8)
    }

    static func maintainRepository(
        repoDirectory: String,
        worktreesDirectory: URL,
        activeWorktreePaths: Set<String>
    ) async {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repoDirectory) else { return }

        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "fetch", "upstream"],
            timeoutSeconds: 60
        )

        let statusRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "status", "--porcelain"],
            timeoutSeconds: 10
        )
        let branchRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--abbrev-ref", "HEAD"],
            timeoutSeconds: 10
        )
        if statusRes.succeeded,
           statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           branchRes.succeeded,
           branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "main" {
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "merge", "--ff-only", "upstream/main"],
                timeoutSeconds: 20
            )
        }

        // Remove stale inactive worktrees older than 24h
        if let items = try? fm.contentsOfDirectory(
            at: worktreesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let cutoff = Date().addingTimeInterval(-24 * 3600)
            for wt in items {
                guard wt.lastPathComponent != "repos" else { continue }
                guard !activeWorktreePaths.contains(wt.path) else { continue }
                if let vals = try? wt.resourceValues(forKeys: [.contentModificationDateKey]),
                   let mtime = vals.contentModificationDate,
                   mtime < cutoff {
                    _ = await ShellHelper.run(
                        executable: "git",
                        arguments: ["-C", repoDirectory, "worktree", "remove", "--force", wt.path],
                        timeoutSeconds: 15
                    )
                }
            }
        }
        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "worktree", "prune"],
            timeoutSeconds: 15
        )
    }

    static func inspectWorktrees(
        worktreesDirectory: URL,
        claudeBurnWorkDir: URL?
    ) async -> [LocalWorktreeProgress] {
        let fm = FileManager.default
        var targets: [(url: URL, sourceLabel: String)] = []

        if let items = try? fm.contentsOfDirectory(
            at: worktreesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let dirs = items.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }.sorted {
                let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return d1 > d2
            }
            for dir in dirs.prefix(15) {
                targets.append((dir, "LeanLawBar"))
            }
        }

        if let claudeBurnWorkDir, fm.fileExists(atPath: claudeBurnWorkDir.path) {
            targets.append((claudeBurnWorkDir, "Claude Burn"))
        }

        var results: [LocalWorktreeProgress] = []
        for target in targets {
            let branchRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", target.url.path, "rev-parse", "--abbrev-ref", "HEAD"],
                timeoutSeconds: 5
            )
            guard branchRes.succeeded else { continue }
            let branch = branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

            let statusRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", target.url.path, "status", "--porcelain"],
                timeoutSeconds: 5
            )
            let dirtyCount = statusRes.succeeded
                ? statusRes.stdout.split(separator: "\n", omittingEmptySubsequences: true).count
                : 0

            var aheadCount = 0
            for baseRef in ["upstream/main", "origin/main", "main"] {
                let aheadRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", target.url.path, "rev-list", "--count", "\(baseRef)..HEAD"],
                    timeoutSeconds: 5
                )
                if aheadRes.succeeded,
                   let parsed = Int(aheadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    aheadCount = parsed
                    break
                }
            }

            if branch != "main" || dirtyCount > 0 || aheadCount > 0 {
                let mtime = try? target.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                let blockID = ActivityAggregator.inferBlockID(from: branch)
                    ?? ActivityAggregator.inferBlockID(from: target.url.lastPathComponent)
                results.append(LocalWorktreeProgress(
                    path: target.url.path,
                    sourceLabel: target.sourceLabel,
                    branch: branch,
                    blockID: blockID,
                    commitsAhead: aheadCount,
                    dirtyFileCount: dirtyCount,
                    lastModified: mtime
                ))
            }
        }
        return results
    }
}
