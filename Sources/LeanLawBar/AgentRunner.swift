import Foundation
import LeanLawBarCore

struct ActiveRunState: Identifiable, Sendable {
    let id: UUID
    let provider: ProviderID
    let assignment: WorkAssignment
    let startedAt: Date
    let logFilePath: String
    let worktreePath: String
    var currentPhase: String
    var lastOutputLine: String
    var recentLines: [String]
    var lastActivityAt: Date
    var changedFilesCount: Int
    var commitsAhead: Int
    var waitingOnLakeLock: Bool

    init(
        id: UUID = UUID(),
        provider: ProviderID,
        assignment: WorkAssignment,
        startedAt: Date,
        logFilePath: String,
        worktreePath: String = "",
        currentPhase: String = "Starting",
        lastOutputLine: String,
        recentLines: [String]? = nil,
        lastActivityAt: Date? = nil,
        changedFilesCount: Int = 0,
        commitsAhead: Int = 0,
        waitingOnLakeLock: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.assignment = assignment
        self.startedAt = startedAt
        self.logFilePath = logFilePath
        self.worktreePath = worktreePath
        self.currentPhase = currentPhase
        self.lastOutputLine = lastOutputLine
        self.recentLines = recentLines ?? (lastOutputLine.isEmpty ? [] : [lastOutputLine])
        self.lastActivityAt = lastActivityAt ?? startedAt
        self.changedFilesCount = changedFilesCount
        self.commitsAhead = commitsAhead
        self.waitingOnLakeLock = waitingOnLakeLock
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

    func terminateNow(waitSync: Bool = false) {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()
        guard let proc, proc.isRunning else { return }
        Self.terminateProcessTree(rootPID: proc.processIdentifier, waitSync: waitSync)
    }

    static func descendantPIDs(of rootPID: pid_t) -> [pid_t] {
        let psRes = ShellHelper.runSync(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,ppid="],
            timeoutSeconds: 3
        )
        guard psRes.succeeded else { return [] }

        var childrenByParent: [pid_t: [pid_t]] = [:]
        for line in psRes.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2,
                  let pidVal = Int32(parts[0]),
                  let ppidVal = Int32(parts[1]) else {
                continue
            }
            childrenByParent[ppidVal, default: []].append(pidVal)
        }

        // BFS then reverse so child leaves are signaled before parents
        var ordered: [pid_t] = []
        var visited: Set<pid_t> = [rootPID]
        var queue: [pid_t] = childrenByParent[rootPID] ?? []
        var idx = 0
        while idx < queue.count {
            let pid = queue[idx]
            idx += 1
            guard visited.insert(pid).inserted else { continue }
            ordered.append(pid)
            if let next = childrenByParent[pid] {
                queue.append(contentsOf: next)
            }
        }
        return ordered.reversed()
    }

    static func hasActiveBuildDescendant(of rootPID: pid_t) -> Bool {
        guard rootPID > 1 else { return false }
        let psRes = ShellHelper.runSync(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,ppid=,comm="],
            timeoutSeconds: 3
        )
        guard psRes.succeeded else { return false }

        var childrenByParent: [pid_t: [pid_t]] = [:]
        var commByPID: [pid_t: String] = [:]
        for line in psRes.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.drop(while: { $0.isWhitespace })
            guard let pidEnd = trimmed.firstIndex(where: { $0.isWhitespace }),
                  let pidVal = Int32(trimmed[..<pidEnd]) else {
                continue
            }
            let afterPid = trimmed[pidEnd...].drop(while: { $0.isWhitespace })
            guard let ppidEnd = afterPid.firstIndex(where: { $0.isWhitespace }),
                  let ppidVal = Int32(afterPid[..<ppidEnd]) else {
                continue
            }
            let comm = afterPid[ppidEnd...].trimmingCharacters(in: .whitespacesAndNewlines)
            childrenByParent[ppidVal, default: []].append(pidVal)
            if !comm.isEmpty {
                commByPID[pidVal] = comm
            }
        }

        var visited: Set<pid_t> = [rootPID]
        var queue: [pid_t] = childrenByParent[rootPID] ?? []
        var idx = 0
        while idx < queue.count {
            let pid = queue[idx]
            idx += 1
            guard visited.insert(pid).inserted else { continue }
            if let comm = commByPID[pid] {
                let base = URL(fileURLWithPath: comm).lastPathComponent.lowercased()
                if base == "lake" || base == "lean" {
                    return true
                }
            }
            if let next = childrenByParent[pid] {
                queue.append(contentsOf: next)
            }
        }
        return false
    }

    static func terminateProcessTree(rootPID: pid_t, waitSync: Bool = false) {
        guard rootPID > 1 else { return }
        let descendants = descendantPIDs(of: rootPID)
        for pid in descendants {
            Darwin.kill(pid, SIGTERM)
        }
        Darwin.kill(rootPID, SIGTERM)

        let killSurvivors = {
            let remaining = descendantPIDs(of: rootPID)
            for pid in remaining {
                Darwin.kill(pid, SIGKILL)
            }
            if Darwin.kill(rootPID, 0) == 0 {
                Darwin.kill(rootPID, SIGKILL)
            }
        }

        if waitSync {
            Thread.sleep(forTimeInterval: 0.6)
            killSurvivors()
        } else {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6) {
                killSurvivors()
            }
        }
    }
}

private actor RepoPreparationCoordinator {
    static let shared = RepoPreparationCoordinator()
    private var activeRepos: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var lastUpstreamFetchByRepo: [String: Date] = [:]
    private var warmingMainRepos: Set<String> = []
    private var protectedWorktrees: [String: Date] = [:]

    func acquire(repoKey: String) async {
        while activeRepos.contains(repoKey) {
            await withCheckedContinuation { cont in
                waiters[repoKey, default: []].append(cont)
            }
        }
        activeRepos.insert(repoKey)
    }

    func release(repoKey: String) {
        activeRepos.remove(repoKey)
        if var list = waiters[repoKey], !list.isEmpty {
            let next = list.removeFirst()
            if list.isEmpty {
                waiters.removeValue(forKey: repoKey)
            } else {
                waiters[repoKey] = list
            }
            next.resume()
        }
    }

    func shouldFetchUpstream(repoKey: String, force: Bool) -> Bool {
        if force { return true }
        guard let last = lastUpstreamFetchByRepo[repoKey] else { return true }
        return Date().timeIntervalSince(last) >= 30.0
    }

    func markUpstreamFetched(repoKey: String) {
        lastUpstreamFetchByRepo[repoKey] = Date()
    }

    func tryBeginMainWarm(repoKey: String) -> Bool {
        if warmingMainRepos.contains(repoKey) {
            return false
        }
        warmingMainRepos.insert(repoKey)
        return true
    }

    func endMainWarm(repoKey: String) {
        warmingMainRepos.remove(repoKey)
    }

    func markWorktreeProtected(path: String, durationSeconds: TimeInterval = 120) {
        let normalized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        protectedWorktrees[normalized] = Date().addingTimeInterval(durationSeconds)
    }

    func activeProtectedWorktrees(now: Date = Date()) -> Set<String> {
        protectedWorktrees = protectedWorktrees.filter { $0.value > now }
        return Set(protectedWorktrees.keys)
    }
}

enum AgentRunner {
    private static func markPreparedWorktree(_ path: String) async {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        await RepoPreparationCoordinator.shared.markWorktreeProtected(path: path)
    }
    static func prepareWorktree(
        repoDirectory: String,
        worktreesDirectory: URL,
        assignment: WorkAssignment,
        provider: ProviderID,
        occupiedWorktreePaths: Set<String> = [],
        adoptedWIPDirectory: URL? = nil,
        burnRepoDirectory: URL = UsageTelemetry.defaultClaudeBurnDir().appendingPathComponent("work/lean-canadian-law", isDirectory: true)
    ) async -> Result<String, NSError> {
        let fm = FileManager.default
        if !fm.fileExists(atPath: worktreesDirectory.path) {
            do {
                try fm.createDirectory(at: worktreesDirectory, withIntermediateDirectories: true)
            } catch {
                return .failure(error as NSError)
            }
        }

        let repoLockKey = URL(fileURLWithPath: repoDirectory, isDirectory: true).standardizedFileURL.path
        await RepoPreparationCoordinator.shared.acquire(repoKey: repoLockKey)
        defer {
            Task { await RepoPreparationCoordinator.shared.release(repoKey: repoLockKey) }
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

        let fetchKey = URL(fileURLWithPath: effectiveRepoDir, isDirectory: true).standardizedFileURL.path
        let hasExistingPRBranch = (assignment.existingHeadRef?.isEmpty == false)
        let forceFetch = (assignment.kind == .prFeedback || hasExistingPRBranch)
        let fetchRes: ShellResult
        if await RepoPreparationCoordinator.shared.shouldFetchUpstream(repoKey: fetchKey, force: forceFetch) {
            fetchRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "fetch", "upstream"],
                timeoutSeconds: 60
            )
            if fetchRes.succeeded {
                await RepoPreparationCoordinator.shared.markUpstreamFetched(repoKey: fetchKey)
            }
        } else {
            fetchRes = ShellResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
        }
        if !fetchRes.succeeded || assignment.kind == .prFeedback || hasExistingPRBranch {
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "fetch", "origin"],
                timeoutSeconds: 60
            )
        }

        let canResumeBurn = (repoSlug == "richardsondx/lean-canadian-law")
            && BurnAdoption.shouldResumeFromBurnImport(for: assignment.kind)
        if canResumeBurn && fm.fileExists(atPath: burnRepoDirectory.path) {
            _ = await adoptBurnWork(
                intoRepoDirectory: effectiveRepoDir,
                burnRepoDirectory: burnRepoDirectory,
                adoptedWIPDirectory: adoptedWIPDirectory
            )
        }

        let adoptedCandidate: BurnImportCandidate? = canResumeBurn
            ? await findMatchingBurnImport(inRepoDirectory: effectiveRepoDir, blockID: assignment.blockID)
            : nil

        let draftSourceDirs: [URL] = [
            burnRepoDirectory.appendingPathComponent("docs/drafts", isDirectory: true),
            URL(fileURLWithPath: effectiveRepoDir, isDirectory: true).appendingPathComponent("docs/drafts", isDirectory: true)
        ]

        let mainAnchor = await resolveMainBaseRef(inRepoDirectory: effectiveRepoDir)
        let baseRef: String
        if (assignment.kind == .prFeedback || assignment.kind == .findingFix),
           let headRef = assignment.existingHeadRef,
           !headRef.isEmpty {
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
                baseRef = upstreamRef.succeeded ? "upstream/\(headRef)" : mainAnchor
            }
        } else if let adopted = adoptedCandidate {
            baseRef = adopted.refName
        } else {
            baseRef = mainAnchor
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
            await linkSrcDataIfNeeded(
                repoSlug: repoSlug,
                effectiveRepoDir: effectiveRepoDir,
                worktreePath: reusablePath
            )
            await seedLakeCacheIfNeeded(
                effectiveRepoDir: effectiveRepoDir,
                worktreePath: reusablePath,
                lakeSeedDirectory: (effectiveRepoDir == repoDirectory)
                    ? worktreesDirectory.appendingPathComponent(".lake-seed", isDirectory: true)
                    : nil
            )
            if adoptedCandidate == nil {
                await fastForwardCleanWorktreeIfNeeded(worktreePath: reusablePath, toBaseRef: baseRef)
            }
            let copiedDrafts = syncMatchingDrafts(
                forBlockID: assignment.blockID,
                fromDirectories: draftSourceDirs,
                toWorktreePath: reusablePath
            )
            if let adopted = adoptedCandidate {
                let cp = await inspectWorktreeCheckpoint(worktreePath: reusablePath)
                if !cp.hasProgress {
                    let mergeRes = await ShellHelper.run(
                        executable: "git",
                        arguments: ["-C", reusablePath, "merge", "--ff-only", adopted.refName],
                        timeoutSeconds: 15
                    )
                    if mergeRes.succeeded {
                        let wipNote = await applyAdoptedWIP(
                            forCandidate: adopted,
                            inRepoDirectory: effectiveRepoDir,
                            toWorktreePath: reusablePath,
                            adoptedWIPDirectory: adoptedWIPDirectory
                        )
                        await writeAdoptedHandoff(
                            assignment: assignment,
                            candidate: adopted,
                            worktreePath: reusablePath,
                            appliedWIPSummary: wipNote,
                            copiedDrafts: copiedDrafts
                        )
                    }
                }
            }
            await markPreparedWorktree(reusablePath)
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
                await linkSrcDataIfNeeded(
                    repoSlug: repoSlug,
                    effectiveRepoDir: effectiveRepoDir,
                    worktreePath: worktreeURL.path
                )
                await seedLakeCacheIfNeeded(
                    effectiveRepoDir: effectiveRepoDir,
                    worktreePath: worktreeURL.path,
                    lakeSeedDirectory: (effectiveRepoDir == repoDirectory)
                        ? worktreesDirectory.appendingPathComponent(".lake-seed", isDirectory: true)
                        : nil
                )
                if adoptedCandidate == nil {
                    await fastForwardCleanWorktreeIfNeeded(worktreePath: worktreeURL.path, toBaseRef: baseRef)
                }
                let copiedDrafts = syncMatchingDrafts(
                    forBlockID: assignment.blockID,
                    fromDirectories: draftSourceDirs,
                    toWorktreePath: worktreeURL.path
                )
                if let adopted = adoptedCandidate {
                    let cp = await inspectWorktreeCheckpoint(worktreePath: worktreeURL.path)
                    if !cp.hasProgress {
                        let mergeRes = await ShellHelper.run(
                            executable: "git",
                            arguments: ["-C", worktreeURL.path, "merge", "--ff-only", adopted.refName],
                            timeoutSeconds: 15
                        )
                        if mergeRes.succeeded {
                            let wipNote = await applyAdoptedWIP(
                                forCandidate: adopted,
                                inRepoDirectory: effectiveRepoDir,
                                toWorktreePath: worktreeURL.path,
                                adoptedWIPDirectory: adoptedWIPDirectory
                            )
                            await writeAdoptedHandoff(
                                assignment: assignment,
                                candidate: adopted,
                                worktreePath: worktreeURL.path,
                                appliedWIPSummary: wipNote,
                                copiedDrafts: copiedDrafts
                            )
                        }
                    }
                }
                await markPreparedWorktree(worktreeURL.path)
                return .success(worktreeURL.path)
            }
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "worktree", "remove", "--force", worktreeURL.path],
                timeoutSeconds: 15
            )
        }

        let branchExists = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", effectiveRepoDir, "show-ref", "--verify", "--quiet", "refs/heads/\(effectiveBranchName)"],
            timeoutSeconds: 5
        )

        var resumedFromAdopted = false
        if branchExists.succeeded, let adopted = adoptedCandidate {
            let aheadCheck = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "rev-list", "--count", "\(mainAnchor)..\(effectiveBranchName)"],
                timeoutSeconds: 5
            )
            let localAhead = Int(aheadCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            if localAhead == 0 {
                let moveRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", effectiveRepoDir, "branch", "-f", effectiveBranchName, adopted.refName],
                    timeoutSeconds: 10
                )
                if moveRes.succeeded {
                    resumedFromAdopted = true
                }
            }
        } else if branchExists.succeeded {
            let revRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", effectiveRepoDir, "rev-list", "--left-right", "--count", "\(baseRef)...refs/heads/\(effectiveBranchName)"],
                timeoutSeconds: 10
            )
            if revRes.succeeded,
               RelayHandoff.shouldFastForwardBranchToBase(
                   leftRightCountOutput: revRes.stdout,
                   isWorktreeClean: true
               ) {
                _ = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", effectiveRepoDir, "branch", "-f", effectiveBranchName, baseRef],
                    timeoutSeconds: 10
                )
            }
        }

        let wtArgs: [String]
        if branchExists.succeeded {
            wtArgs = ["-C", effectiveRepoDir, "worktree", "add", worktreeURL.path, effectiveBranchName]
        } else {
            wtArgs = ["-C", effectiveRepoDir, "worktree", "add", "-b", effectiveBranchName, worktreeURL.path, baseRef]
            if adoptedCandidate != nil && baseRef == adoptedCandidate?.refName {
                resumedFromAdopted = true
            }
        }

        let addRes = await ShellHelper.run(executable: "git", arguments: wtArgs, timeoutSeconds: 30)
        if !addRes.succeeded {
            return .failure(NSError(
                domain: "LeanLawBar.AgentRunner",
                code: Int(addRes.exitCode),
                userInfo: [NSLocalizedDescriptionKey: addRes.stderr.isEmpty ? "git worktree add failed" : addRes.stderr]
            ))
        }

        // Link gitignored src-data and clone CoW .lake cache into worktree so builds stay incremental
        await linkSrcDataIfNeeded(
            repoSlug: repoSlug,
            effectiveRepoDir: effectiveRepoDir,
            worktreePath: worktreeURL.path
        )
        await seedLakeCacheIfNeeded(
            effectiveRepoDir: effectiveRepoDir,
            worktreePath: worktreeURL.path,
            lakeSeedDirectory: (effectiveRepoDir == repoDirectory)
                ? worktreesDirectory.appendingPathComponent(".lake-seed", isDirectory: true)
                : nil
        )

        // Carry over matching Stage-1/Stage-2 drafts (including filename & header block-ID matches)
        let copiedDrafts = syncMatchingDrafts(
            forBlockID: assignment.blockID,
            fromDirectories: draftSourceDirs,
            toWorktreePath: worktreeURL.path
        )

        if resumedFromAdopted, let adopted = adoptedCandidate {
            let wipNote = await applyAdoptedWIP(
                forCandidate: adopted,
                inRepoDirectory: effectiveRepoDir,
                toWorktreePath: worktreeURL.path,
                adoptedWIPDirectory: adoptedWIPDirectory
            )
            await writeAdoptedHandoff(
                assignment: assignment,
                candidate: adopted,
                worktreePath: worktreeURL.path,
                appliedWIPSummary: wipNote,
                copiedDrafts: copiedDrafts
            )
        }

        await markPreparedWorktree(worktreeURL.path)
        return .success(worktreeURL.path)
    }

    static func adoptBurnWork(
        intoRepoDirectory repoDirectory: String,
        burnRepoDirectory: URL = UsageTelemetry.defaultClaudeBurnDir().appendingPathComponent("work/lean-canadian-law", isDirectory: true),
        adoptedWIPDirectory: URL? = nil
    ) async -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repoDirectory), fm.fileExists(atPath: burnRepoDirectory.path) else {
            return []
        }
        var imported: [String] = []

        // 1. Non-destructively copy or update draft markdown/files into <repo>/docs/drafts/
        let burnDrafts = burnRepoDirectory.appendingPathComponent("docs/drafts", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(
            at: burnDrafts,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let dstDrafts = URL(fileURLWithPath: repoDirectory, isDirectory: true)
                .appendingPathComponent("docs/drafts", isDirectory: true)
            for src in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let srcVals = try? src.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      srcVals.isRegularFile == true else {
                    continue
                }
                try? fm.createDirectory(at: dstDrafts, withIntermediateDirectories: true)
                let dst = dstDrafts.appendingPathComponent(src.lastPathComponent, isDirectory: false)
                if !fm.fileExists(atPath: dst.path) {
                    if (try? fm.copyItem(at: src, to: dst)) != nil {
                        imported.append("Copied draft \(src.lastPathComponent)")
                    }
                } else if let srcMTime = srcVals.contentModificationDate,
                          let dstVals = try? dst.resourceValues(forKeys: [.contentModificationDateKey]),
                          let dstMTime = dstVals.contentModificationDate,
                          srcMTime > dstMTime,
                          let srcData = try? Data(contentsOf: src),
                          let dstData = try? Data(contentsOf: dst),
                          srcData != dstData {
                    if (try? srcData.write(to: dst, options: .atomic)) != nil {
                        imported.append("Updated draft \(src.lastPathComponent)")
                    }
                }
            }
        }

        // 2. Fetch non-main burn branches that have commits ahead of main into refs/heads/burn-import/* (updating if advanced)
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

                let safeBranch = BurnAdoption.sanitizedImportBranchName(branch)
                guard !safeBranch.isEmpty else { continue }
                let targetRef = "refs/heads/burn-import/\(safeBranch)"

                let oldSHARes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", repoDirectory, "rev-parse", "--verify", "--quiet", targetRef],
                    timeoutSeconds: 5
                )
                let oldSHA = oldSHARes.succeeded ? oldSHARes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""

                let fetchRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", repoDirectory, "fetch", burnRepoDirectory.path, "+refs/heads/\(branch):\(targetRef)"],
                    timeoutSeconds: 20
                )
                if fetchRes.succeeded {
                    let newSHARes = await ShellHelper.run(
                        executable: "git",
                        arguments: ["-C", repoDirectory, "rev-parse", "--verify", "--quiet", targetRef],
                        timeoutSeconds: 5
                    )
                    let newSHA = newSHARes.succeeded ? newSHARes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    let shortSHA = String(newSHA.prefix(7))
                    if !newSHA.isEmpty && newSHA != oldSHA {
                        let verb = oldSHA.isEmpty ? "Imported" : "Updated"
                        imported.append("\(verb) branch burn-import/\(safeBranch) (+\(ahead) commit\(ahead == 1 ? "" : "s"), \(shortSHA))")
                    }
                }
            }
        }

        // 3. Snapshot any uncommitted tracked/untracked WIP read-only from ~/.claude/burn/work/lean-canadian-law
        if let wipRoot = adoptedWIPDirectory {
            let headBranchRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", burnRepoDirectory.path, "rev-parse", "--abbrev-ref", "HEAD"],
                timeoutSeconds: 5
            )
            let headSHARes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", burnRepoDirectory.path, "rev-parse", "HEAD"],
                timeoutSeconds: 5
            )
            let currentBranch = headBranchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let headSHA = headSHARes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

            if headBranchRes.succeeded, headSHARes.succeeded,
               !currentBranch.isEmpty, currentBranch != "main", currentBranch != "HEAD", !headSHA.isEmpty {
                let safeBranch = BurnAdoption.sanitizedImportBranchName(currentBranch)
                if !safeBranch.isEmpty {
                    let slotDir = wipRoot.appendingPathComponent(safeBranch, isDirectory: true)
                    let statusRes = await ShellHelper.run(
                        executable: "git",
                        arguments: ["-C", burnRepoDirectory.path, "status", "--porcelain", "-z", "-uall"],
                        timeoutSeconds: 10
                    )
                    let parsed = BurnAdoption.parsePorcelainZStatus(statusRes.succeeded ? statusRes.stdout : "")
                    if !parsed.hasTrackedChanges && parsed.untrackedRelativePaths.isEmpty {
                        if fm.fileExists(atPath: slotDir.path) {
                            try? fm.removeItem(at: slotDir)
                        }
                    } else {
                        try? fm.removeItem(at: slotDir)
                        try? fm.createDirectory(at: slotDir, withIntermediateDirectories: true)

                        var hasTrackedPatch = false
                        if parsed.hasTrackedChanges {
                            let diffRes = await ShellHelper.run(
                                executable: "git",
                                arguments: [
                                    "-C", burnRepoDirectory.path,
                                    "diff", "--binary", "HEAD", "--", ".",
                                    ":(exclude)docs/drafts",
                                    ":(exclude).lake",
                                    ":(exclude)src-data",
                                    ":(exclude)\(RelayHandoff.handoffFileName)"
                                ],
                                timeoutSeconds: 15
                            )
                            if diffRes.succeeded && !diffRes.stdout.isEmpty {
                                let patchURL = slotDir.appendingPathComponent("tracked.patch", isDirectory: false)
                                if (try? diffRes.stdout.write(to: patchURL, atomically: true, encoding: .utf8)) != nil {
                                    hasTrackedPatch = true
                                }
                            }
                        }

                        var copiedUntracked: [String] = []
                        let resolvedRootPath = burnRepoDirectory.resolvingSymlinksInPath().path
                        let untrackedDstRoot = slotDir.appendingPathComponent("untracked", isDirectory: true)
                        for rel in parsed.untrackedRelativePaths {
                            let src = burnRepoDirectory.appendingPathComponent(rel, isDirectory: false)
                            let resolvedSrcPath = src.resolvingSymlinksInPath().path
                            guard resolvedSrcPath.hasPrefix(resolvedRootPath + "/"),
                                  let vals = try? src.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                                  vals.isRegularFile == true,
                                  vals.isSymbolicLink != true,
                                  (vals.fileSize ?? 0) <= 5_000_000 else {
                                continue
                            }
                            let dst = untrackedDstRoot.appendingPathComponent(rel, isDirectory: false)
                            try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                            if (try? fm.copyItem(at: src, to: dst)) != nil {
                                copiedUntracked.append(rel)
                            }
                        }

                        if hasTrackedPatch || !copiedUntracked.isEmpty {
                            let meta = AdoptedWIPMetadata(
                                sourceBranch: currentBranch,
                                safeBranch: safeBranch,
                                headSHA: headSHA,
                                capturedAt: Date(),
                                hasTrackedPatch: hasTrackedPatch,
                                untrackedFiles: copiedUntracked
                            )
                            let encoder = JSONEncoder()
                            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                            encoder.dateEncodingStrategy = .iso8601
                            if let data = try? encoder.encode(meta) {
                                try? data.write(to: slotDir.appendingPathComponent("meta.json", isDirectory: false), options: .atomic)
                            }
                            imported.append("Captured uncommitted WIP from \(currentBranch)")
                        } else {
                            try? fm.removeItem(at: slotDir)
                        }
                    }
                }
            }
        }

        return imported
    }

    private static func resolveMainBaseRef(inRepoDirectory repoDirectory: String) async -> String {
        let upstreamCheck = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--verify", "upstream/main"],
            timeoutSeconds: 5
        )
        if upstreamCheck.succeeded {
            return "upstream/main"
        }
        let originCheck = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--verify", "origin/main"],
            timeoutSeconds: 5
        )
        if originCheck.succeeded {
            return "origin/main"
        }
        return "HEAD"
    }

    private static func fastForwardCleanWorktreeIfNeeded(
        worktreePath: String,
        toBaseRef baseRef: String
    ) async {
        let statusRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "status", "--porcelain"],
            timeoutSeconds: 10
        )
        let isClean = statusRes.succeeded
            && statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard isClean else { return }
        let revRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "rev-list", "--left-right", "--count", "\(baseRef)...HEAD"],
            timeoutSeconds: 10
        )
        guard revRes.succeeded,
              RelayHandoff.shouldFastForwardBranchToBase(
                  leftRightCountOutput: revRes.stdout,
                  isWorktreeClean: true
              ) else {
            return
        }
        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "merge", "--ff-only", baseRef],
            timeoutSeconds: 20
        )
    }

    private static func syncPinnedSourceDataIfNeeded(
        repoDirectory: String,
        repoLockKey: String,
        activeWorktreePathsProvider: @escaping @Sendable () async -> Set<String>
    ) async {
        let fm = FileManager.default
        let pinURL = URL(fileURLWithPath: repoDirectory, isDirectory: true)
            .appendingPathComponent("docs/source-commit.txt", isDirectory: false)
        guard let pinText = try? String(contentsOf: pinURL, encoding: .utf8) else { return }

        let destURL = URL(fileURLWithPath: repoDirectory, isDirectory: true)
            .appendingPathComponent("src-data/laws-lois-xml", isDirectory: true)
        var currentHead: String?
        var isDirty = false
        if fm.fileExists(atPath: destURL.appendingPathComponent(".git").path) {
            let headRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", destURL.path, "rev-parse", "HEAD"],
                timeoutSeconds: 10
            )
            currentHead = headRes.succeeded ? headRes.stdout : nil
            let statusRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", destURL.path, "status", "--porcelain"],
                timeoutSeconds: 10
            )
            isDirty = !statusRes.succeeded
                || !statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        guard let targetPin = RelayHandoff.requiredSourceCommitSync(
            pinnedCommitText: pinText,
            currentHead: currentHead,
            isDirty: isDirty
        ) else {
            return
        }

        guard await activeWorktreePathsProvider().isEmpty else { return }

        await RepoPreparationCoordinator.shared.acquire(repoKey: repoLockKey)
        defer {
            Task { await RepoPreparationCoordinator.shared.release(repoKey: repoLockKey) }
        }

        let liveActive = await activeWorktreePathsProvider()
        let protected = await RepoPreparationCoordinator.shared.activeProtectedWorktrees()
        guard liveActive.isEmpty && protected.isEmpty else { return }

        var synced = false
        if fm.fileExists(atPath: destURL.appendingPathComponent(".git").path) {
            let normalizedHead = currentHead?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalizedHead != targetPin {
                let fetchRes = await ShellHelper.run(
                    executable: "git",
                    arguments: [
                        "-C", destURL.path,
                        "fetch", "--depth", "1",
                        "https://github.com/justicecanada/laws-lois-xml.git",
                        targetPin
                    ],
                    timeoutSeconds: 300
                )
                guard fetchRes.succeeded else { return }
            }
            let checkoutRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", destURL.path, "checkout", "--force", "--detach", targetPin],
                timeoutSeconds: 60
            )
            guard checkoutRes.succeeded else { return }
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", destURL.path, "clean", "-fd"],
                timeoutSeconds: 30
            )
            let verifyRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", destURL.path, "rev-parse", "HEAD"],
                timeoutSeconds: 10
            )
            synced = verifyRes.succeeded
                && verifyRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetPin
        } else if !fm.fileExists(atPath: destURL.path) {
            let fetchScript = URL(fileURLWithPath: repoDirectory, isDirectory: true)
                .appendingPathComponent("tools/fetch-source.sh", isDirectory: false)
            if fm.fileExists(atPath: fetchScript.path) {
                let scriptRes = await ShellHelper.run(
                    executable: "/bin/sh",
                    arguments: ["tools/fetch-source.sh"],
                    workingDirectory: repoDirectory,
                    timeoutSeconds: 300
                )
                synced = scriptRes.succeeded
            }
        }

        guard synced else { return }
        let generateScript = URL(fileURLWithPath: repoDirectory, isDirectory: true)
            .appendingPathComponent("tools/generate.py", isDirectory: false)
        if fm.fileExists(atPath: generateScript.path) {
            _ = await ShellHelper.run(
                executable: "python3",
                arguments: ["tools/generate.py", "parse"],
                workingDirectory: repoDirectory,
                timeoutSeconds: 300
            )
        }
    }

    private static func findMatchingBurnImport(
        inRepoDirectory repoDirectory: String,
        blockID: String
    ) async -> BurnImportCandidate? {
        let refsRes = await ShellHelper.run(
            executable: "git",
            arguments: [
                "-C", repoDirectory,
                "for-each-ref",
                "--format=%(refname:short)%09%(objectname:short)%09%(committerdate:unix)",
                "refs/heads/burn-import/"
            ],
            timeoutSeconds: 10
        )
        guard refsRes.succeeded else { return nil }

        let baseMainRef = await resolveMainBaseRef(inRepoDirectory: repoDirectory)
        var candidates: [BurnImportCandidate] = []

        for line in refsRes.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let refName = parts[0]
            let shortSHA = parts[1]
            let timestamp = Int(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

            let aheadRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "rev-list", "--count", "\(baseMainRef)..\(refName)"],
                timeoutSeconds: 5
            )
            let aheadCount = Int(aheadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            guard aheadCount > 0 else { continue }

            let subjectsRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "log", "--format=%s", "-n", "25", "\(baseMainRef)..\(refName)"],
                timeoutSeconds: 5
            )
            let subjects = subjectsRes.succeeded
                ? subjectsRes.stdout.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                : []

            let filesRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "diff", "--name-only", "\(baseMainRef)..\(refName)"],
                timeoutSeconds: 5
            )
            let changedPaths = filesRes.succeeded
                ? filesRes.stdout.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                : []

            candidates.append(BurnImportCandidate(
                refName: refName,
                shortSHA: shortSHA,
                committerTimestamp: timestamp,
                aheadCount: aheadCount,
                commitSubjects: subjects,
                changedPaths: changedPaths
            ))
        }

        return BurnAdoption.selectMatchingBurnImport(for: blockID, candidates: candidates)
    }

    private static func syncMatchingDrafts(
        forBlockID blockID: String,
        fromDirectories sourceDirs: [URL],
        toWorktreePath worktreePath: String
    ) -> [String] {
        let fm = FileManager.default
        let wtDrafts = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent("docs/drafts", isDirectory: true)
        var synced: [String] = []
        var seenDirs = Set<String>()

        for dir in sourceDirs {
            let stdPath = dir.standardizedFileURL.path
            guard seenDirs.insert(stdPath).inserted else { continue }
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for src in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let srcVals = try? src.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      srcVals.isRegularFile == true else {
                    continue
                }
                let headerText = readDraftHeader(url: src)
                guard BurnAdoption.draftMatchesBlock(fileName: src.lastPathComponent, headerText: headerText, blockID: blockID) else {
                    continue
                }
                try? fm.createDirectory(at: wtDrafts, withIntermediateDirectories: true)
                let dst = wtDrafts.appendingPathComponent(src.lastPathComponent, isDirectory: false)
                if !fm.fileExists(atPath: dst.path) {
                    if (try? fm.copyItem(at: src, to: dst)) != nil {
                        synced.append(src.lastPathComponent)
                    }
                } else if let srcMTime = srcVals.contentModificationDate,
                          let dstVals = try? dst.resourceValues(forKeys: [.contentModificationDateKey]),
                          let dstMTime = dstVals.contentModificationDate,
                          srcMTime > dstMTime,
                          let srcData = try? Data(contentsOf: src),
                          let dstData = try? Data(contentsOf: dst),
                          srcData != dstData {
                    if (try? srcData.write(to: dst, options: .atomic)) != nil {
                        synced.append(src.lastPathComponent)
                    }
                }
            }
        }

        return synced
    }

    private static func readDraftHeader(url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let chunk = (try? handle.read(upToCount: 2048)) ?? Data()
        return String(data: chunk, encoding: .utf8) ?? ""
    }

    private static func applyAdoptedWIP(
        forCandidate candidate: BurnImportCandidate,
        inRepoDirectory repoDirectory: String,
        toWorktreePath worktreePath: String,
        adoptedWIPDirectory: URL?
    ) async -> String? {
        guard let wipRoot = adoptedWIPDirectory else { return nil }
        let safeBranch = BurnAdoption.sanitizedImportBranchName(candidate.refName)
        guard !safeBranch.isEmpty else { return nil }
        let slotDir = wipRoot.appendingPathComponent(safeBranch, isDirectory: true)
        let metaURL = slotDir.appendingPathComponent("meta.json", isDirectory: false)

        guard let metaData = try? Data(contentsOf: metaURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let meta = try? decoder.decode(AdoptedWIPMetadata.self, from: metaData) else { return nil }

        let refSHARes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--verify", "refs/heads/\(candidate.refName)"],
            timeoutSeconds: 5
        )
        let refSHA = refSHARes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard refSHARes.succeeded, refSHA == meta.headSHA else {
            return nil
        }

        var parts: [String] = []
        let fm = FileManager.default
        if meta.hasTrackedPatch {
            let patchURL = slotDir.appendingPathComponent("tracked.patch", isDirectory: false)
            if fm.fileExists(atPath: patchURL.path) {
                var applyRes = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", worktreePath, "apply", "--3way", patchURL.path],
                    timeoutSeconds: 15
                )
                if !applyRes.succeeded {
                    applyRes = await ShellHelper.run(
                        executable: "git",
                        arguments: ["-C", worktreePath, "apply", patchURL.path],
                        timeoutSeconds: 15
                    )
                }
                if applyRes.succeeded {
                    parts.append("applied tracked WIP patch")
                }
            }
        }

        let untrackedRoot = slotDir.appendingPathComponent("untracked", isDirectory: true)
        var restoredCount = 0
        for rel in meta.untrackedFiles where BurnAdoption.isSafeRelativeWIPPath(rel) {
            let src = untrackedRoot.appendingPathComponent(rel, isDirectory: false)
            let dst = URL(fileURLWithPath: worktreePath, isDirectory: true).appendingPathComponent(rel, isDirectory: false)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) else { continue }
            try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.copyItem(at: src, to: dst)) != nil {
                restoredCount += 1
            }
        }
        if restoredCount > 0 {
            parts.append("restored \(restoredCount) untracked WIP file\(restoredCount == 1 ? "" : "s")")
        }

        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func writeAdoptedHandoff(
        assignment: WorkAssignment,
        candidate: BurnImportCandidate,
        worktreePath: String,
        appliedWIPSummary: String?,
        copiedDrafts: [String]
    ) async {
        let baseMainRef = await resolveMainBaseRef(inRepoDirectory: worktreePath)
        let logRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "log", "--oneline", "-n", "15", "\(baseMainRef)..HEAD"],
            timeoutSeconds: 10
        )
        let aheadCommitsLog = logRes.succeeded ? logRes.stdout : ""
        let md = BurnAdoption.renderAdoptedHandoffMarkdown(
            assignment: assignment,
            candidate: candidate,
            aheadCommitsLog: aheadCommitsLog,
            appliedWIPSummary: appliedWIPSummary,
            copiedDrafts: copiedDrafts
        )
        await writeHandoffFile(markdown: md, inWorktree: worktreePath)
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
                "--output-format", "stream-json",
                "--verbose"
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
                "--output-format", "stream-json"
            ]
            if providerConfig.permissionProfile == .auto {
                args.append("--dangerously-skip-permissions")
            }
            if !plan.primaryModel.isEmpty {
                args.append(contentsOf: ["--model", plan.primaryModel])
            }
            if plan.primaryEffort != .default {
                args.append(contentsOf: ["--effort", plan.primaryEffort.rawValue])
            }
            return args

        case .codex:
            var args: [String]
            if providerConfig.permissionProfile == .auto {
                args = ["exec", "-C", worktreePath, "-s", "danger-full-access", "-c", "approval_policy=\"never\""]
            } else {
                args = ["exec", "-C", worktreePath, "--approve-for-me", "-s", "workspace-write"]
            }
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

    static func lakeShimScript(shimsDirPath: String) -> String {
        HostBuildShims.lakeShimScript(shimsDirPath: shimsDirPath)
    }

    static func leanShimScript(shimsDirPath: String) -> String {
        HostBuildShims.leanShimScript(shimsDirPath: shimsDirPath)
    }

    @discardableResult
    static func ensureHostShims(shimsDirectory: URL, locksDirectory: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: shimsDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: shimsDirectory.appendingPathComponent("sysroots", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: locksDirectory.appendingPathComponent("lake", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: locksDirectory.appendingPathComponent("lean", isDirectory: true), withIntermediateDirectories: true)

            let lakeURL = shimsDirectory.appendingPathComponent("lake", isDirectory: false)
            let desiredLake = lakeShimScript(shimsDirPath: shimsDirectory.path)
            if (try? String(contentsOf: lakeURL, encoding: .utf8)) != desiredLake {
                try desiredLake.write(to: lakeURL, atomically: true, encoding: .utf8)
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lakeURL.path)

            let leanURL = shimsDirectory.appendingPathComponent("lean", isDirectory: false)
            let desiredLean = leanShimScript(shimsDirPath: shimsDirectory.path)
            if (try? String(contentsOf: leanURL, encoding: .utf8)) != desiredLean {
                try desiredLean.write(to: leanURL, atomically: true, encoding: .utf8)
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leanURL.path)

            let zdotdir = shimsDirectory.appendingPathComponent("zdotdir", isDirectory: true)
            try fm.createDirectory(at: zdotdir, withIntermediateDirectories: true)
            for dotfile in HostBuildShims.zshStartupShimFiles {
                let dotfileURL = zdotdir.appendingPathComponent(dotfile, isDirectory: false)
                let desired = HostBuildShims.zshStartupShimScript(dotfileName: dotfile, shimsDirPath: shimsDirectory.path)
                if (try? String(contentsOf: dotfileURL, encoding: .utf8)) != desired {
                    try desired.write(to: dotfileURL, atomically: true, encoding: .utf8)
                }
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dotfileURL.path)
            }
            return true
        } catch {
            return false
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
        shimsDirectory: URL? = nil,
        locksDirectory: URL? = nil,
        maxConcurrentLakeBuilds: Int = 1,
        maxConcurrentLeanProcs: Int = 1,
        leanThreadsPerProcess: Int = 1,
        handle: ActiveProcessHandle,
        onUpdate: @escaping @Sendable (ParsedStreamUpdate) -> Void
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

        var workerEnv = ShellHelper.enrichedEnvironment()
        var customCodexHomePath: String?
        if provider == .codex,
           let customHome = UsageTelemetry.resolvedCustomCodexHome(overridePath: providerConfig.profileHomeOverride) {
            try? FileManager.default.createDirectory(at: customHome, withIntermediateDirectories: true)
            workerEnv["CODEX_HOME"] = customHome.path
            customCodexHomePath = customHome.path
        }
        if let shimsDirectory {
            let effectiveLocks = locksDirectory ?? shimsDirectory.deletingLastPathComponent().appendingPathComponent("locks", isDirectory: true)
            if ensureHostShims(shimsDirectory: shimsDirectory, locksDirectory: effectiveLocks) {
                let currentPath = workerEnv["PATH"] ?? ""
                workerEnv["PATH"] = shimsDirectory.path + (currentPath.isEmpty ? "" : ":\(currentPath)")
                workerEnv["LEANLAWBAR_SHIMS_DIR"] = shimsDirectory.path
                workerEnv["LEANLAWBAR_LAKE_SHIM"] = shimsDirectory.appendingPathComponent("lake").path
                workerEnv["LEANLAWBAR_LEAN_SHIM"] = shimsDirectory.appendingPathComponent("lean").path
                workerEnv["LEANLAWBAR_LAKE_LOCK_DIR"] = effectiveLocks.path
                workerEnv["LEANLAWBAR_MAX_LAKE_BUILDS"] = String(min(4, max(1, maxConcurrentLakeBuilds)))
                workerEnv["LEANLAWBAR_MAX_LEAN_PROCS"] = String(min(4, max(1, maxConcurrentLeanProcs)))
                workerEnv["LEANLAWBAR_LEAN_THREADS"] = String(min(4, max(1, leanThreadsPerProcess)))
                let zdotdir = shimsDirectory.appendingPathComponent("zdotdir", isDirectory: true)
                if let origZdotdir = workerEnv["ZDOTDIR"], !origZdotdir.isEmpty, origZdotdir != zdotdir.path {
                    workerEnv["LEANLAWBAR_ORIG_ZDOTDIR"] = origZdotdir
                } else {
                    workerEnv["LEANLAWBAR_ORIG_ZDOTDIR"] = NSHomeDirectory()
                }
                workerEnv["ZDOTDIR"] = zdotdir.path
            }
        }
        let capturedEnv = workerEnv
        let capturedProfileNote = customCodexHomePath.map { "Codex Profile: \($0)\n" } ?? ""

        return await Task.detached(priority: .utility) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            let logHandle = try? FileHandle(forWritingTo: logURL)
            defer { try? logHandle?.close() }

            let header = "=== LeanLawBar Run (\(provider.displayName) · \(plan.shortBadgeLabel)) @ \(ISO8601DateFormatter().string(from: Date())) ===\nWorktree: \(worktreePath)\n\(capturedProfileNote)\n"
            if let hd = header.data(using: .utf8) {
                logHandle?.write(hd)
            }

            let proc = Process()
            let fm = FileManager.default
            if fm.isExecutableFile(atPath: "/usr/sbin/taskpolicy") && fm.isExecutableFile(atPath: "/usr/bin/nice") {
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/taskpolicy")
                proc.arguments = ["-c", "utility", "/usr/bin/nice", "-n", "10", exePath] + args
            } else {
                proc.executableURL = URL(fileURLWithPath: exePath)
                proc.arguments = args
            }
            proc.qualityOfService = .utility
            proc.currentDirectoryURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            proc.environment = capturedEnv
            proc.standardInput = FileHandle.nullDevice

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            final class TailTracker: @unchecked Sendable {
                private let lock = NSLock()
                private let provider: ProviderID
                private var lastLines: [String] = []
                private var finalSummary: String?
                private var outBuffer = Data()
                private var errBuffer = Data()
                private var lastOutputAt = Date()
                private var waitingOnLakeLock = false

                init(provider: ProviderID) {
                    self.provider = provider
                }

                func append(
                    data: Data,
                    isErrorPipe: Bool,
                    flushRemainder: Bool = false,
                    logHandle: FileHandle?,
                    onUpdate: @Sendable (ParsedStreamUpdate) -> Void
                ) {
                    var pendingLines: [String] = []
                    lock.lock()
                    if !data.isEmpty {
                        lastOutputAt = Date()
                    }
                    if isErrorPipe {
                        errBuffer.append(data)
                        pendingLines = drainLines(from: &errBuffer, flushRemainder: flushRemainder)
                    } else {
                        outBuffer.append(data)
                        pendingLines = drainLines(from: &outBuffer, flushRemainder: flushRemainder)
                    }
                    for clean in pendingLines {
                        let parsed = StreamEventParser.parseLine(clean, provider: provider)
                        if let wait = parsed.waitingOnLakeLock {
                            waitingOnLakeLock = wait
                        }
                        if let logText = parsed.logLine, !logText.isEmpty,
                           let d = (logText + "\n").data(using: .utf8) {
                            logHandle?.write(d)
                        }
                        if let summaryLine = parsed.finalSummary, !summaryLine.isEmpty {
                            finalSummary = summaryLine
                        }
                        let recordedLine = parsed.detailLine ?? parsed.logLine
                        if let recordedLine, !recordedLine.isEmpty {
                            lastLines.append(recordedLine)
                            if lastLines.count > 25 {
                                lastLines.removeFirst(lastLines.count - 25)
                            }
                        }
                        if parsed.phase != nil || parsed.detailLine != nil || parsed.waitingOnLakeLock != nil {
                            onUpdate(parsed)
                        }
                    }
                    lock.unlock()
                }

                func activityState() -> (lastOutputAt: Date, waitingOnLakeLock: Bool) {
                    lock.lock()
                    defer { lock.unlock() }
                    return (lastOutputAt, waitingOnLakeLock)
                }

                func appendSystemNote(_ note: String, logHandle: FileHandle?) {
                    lock.lock()
                    if let data = note.data(using: .utf8) {
                        logHandle?.write(data)
                    }
                    lock.unlock()
                }

                private func drainLines(from buffer: inout Data, flushRemainder: Bool) -> [String] {
                    var result: [String] = []
                    let newline = UInt8(ascii: "\n")
                    while let idx = buffer.firstIndex(of: newline) {
                        let slice = buffer.subdata(in: buffer.startIndex..<idx)
                        buffer.removeSubrange(buffer.startIndex...idx)
                        if let s = String(data: slice, encoding: .utf8) {
                            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                result.append(clean)
                            }
                        }
                    }
                    if flushRemainder && !buffer.isEmpty {
                        if let s = String(data: buffer, encoding: .utf8) {
                            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                result.append(clean)
                            }
                        }
                        buffer.removeAll()
                    }
                    return result
                }

                func snapshot() -> [String] {
                    lock.lock()
                    defer { lock.unlock() }
                    return lastLines
                }

                func summary(exitCode: Int32) -> String {
                    lock.lock()
                    defer { lock.unlock() }
                    let tail = StreamEventParser.bestSummaryLine(from: lastLines, explicitFinalSummary: finalSummary)
                        ?? (exitCode == 0 ? "Completed" : "Exited with status \(exitCode)")
                    return String(tail.prefix(160))
                }
            }

            let tracker = TailTracker(provider: provider)
            outPipe.fileHandleForReading.readabilityHandler = { fh in
                let chunk = fh.availableData
                if !chunk.isEmpty {
                    tracker.append(data: chunk, isErrorPipe: false, logHandle: logHandle, onUpdate: onUpdate)
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { fh in
                let chunk = fh.availableData
                if !chunk.isEmpty {
                    tracker.append(data: chunk, isErrorPipe: true, logHandle: logHandle, onUpdate: onUpdate)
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
                enum Kind {
                    case none
                    case deadline
                    case silentStall(minutes: Int)
                }

                private let lock = NSLock()
                private var value: Kind = .none
                func markTimedOut() {
                    lock.lock()
                    value = .deadline
                    lock.unlock()
                }
                func markSilentStall(minutes: Int) {
                    lock.lock()
                    value = .silentStall(minutes: minutes)
                    lock.unlock()
                }
                func currentKind() -> Kind {
                    lock.lock()
                    defer { lock.unlock() }
                    return value
                }
            }

            let timeoutState = TimeoutState()
            let idleStallSeconds: TimeInterval = 12 * 60
            let deadline = Date().addingTimeInterval(TimeInterval(max(1, maxRunMinutes) * 60))
            let watchdog = DispatchWorkItem {
                var lastBuildCheckAt = Date.distantPast
                while proc.isRunning {
                    let now = Date()
                    if now >= deadline {
                        timeoutState.markTimedOut()
                        ActiveProcessHandle.terminateProcessTree(rootPID: proc.processIdentifier, waitSync: true)
                        break
                    }
                    let activity = tracker.activityState()
                    if !activity.waitingOnLakeLock
                        && now.timeIntervalSince(activity.lastOutputAt) >= idleStallSeconds
                        && now.timeIntervalSince(lastBuildCheckAt) >= 30 {
                        lastBuildCheckAt = now
                        let hasBuild = ActiveProcessHandle.hasActiveBuildDescendant(of: proc.processIdentifier)
                        if StreamEventParser.shouldTerminateForSilentStall(
                            now: now,
                            lastOutputAt: activity.lastOutputAt,
                            waitingOnLakeLock: activity.waitingOnLakeLock,
                            hasActiveBuildChild: hasBuild,
                            idleStallSeconds: idleStallSeconds
                        ) {
                            let mins = Int(idleStallSeconds / 60)
                            tracker.appendSystemNote(
                                "\n[LeanLawBar] Terminating stalled worker after \(mins)m with no output.\n",
                                logHandle: logHandle
                            )
                            timeoutState.markSilentStall(minutes: mins)
                            ActiveProcessHandle.terminateProcessTree(rootPID: proc.processIdentifier, waitSync: true)
                            break
                        }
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
            tracker.append(data: remOut, isErrorPipe: false, flushRemainder: true, logHandle: logHandle, onUpdate: onUpdate)
            let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
            tracker.append(data: remErr, isErrorPipe: true, flushRemainder: true, logHandle: logHandle, onUpdate: onUpdate)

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
            switch timeoutState.currentKind() {
            case .deadline:
                return HeadlessExecutionResult(
                    succeeded: false,
                    summary: "Timed out after \(maxRunMinutes)m",
                    timedOut: true,
                    cancelledByUser: false,
                    exitCode: proc.terminationStatus,
                    recentLines: recent
                )
            case .silentStall(let mins):
                return HeadlessExecutionResult(
                    succeeded: false,
                    summary: "Stalled (no output for \(mins)m)",
                    timedOut: true,
                    cancelledByUser: false,
                    exitCode: proc.terminationStatus,
                    recentLines: recent
                )
            case .none:
                break
            }

            let summaryText = tracker.summary(exitCode: proc.terminationStatus)
            let combinedOutput = ([summaryText] + recent).joined(separator: "\n").lowercased()
            let permissionDenied = combinedOutput.contains("jetski: no output produced")
                || combinedOutput.contains("permission that headless mode cannot prompt for")
            let ok = proc.terminationStatus == 0 && !permissionDenied
            return HeadlessExecutionResult(
                succeeded: ok,
                summary: summaryText,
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

    static func quickWorktreeStats(worktreePath: String) async -> (changedFiles: Int, commitsAhead: Int) {
        guard !worktreePath.isEmpty else { return (0, 0) }
        let statusRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "status", "--porcelain"],
            timeoutSeconds: 5
        )
        let changed = statusRes.succeeded
            ? statusRes.stdout.split(separator: "\n", omittingEmptySubsequences: true).count
            : 0
        var ahead = 0
        for baseRef in ["upstream/main", "origin/main", "main"] {
            let aheadRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", worktreePath, "rev-list", "--count", "\(baseRef)..HEAD"],
                timeoutSeconds: 5
            )
            if aheadRes.succeeded,
               let parsed = Int(aheadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) {
                ahead = parsed
                break
            }
        }
        return (changed, ahead)
    }

    static func linkSrcDataIfNeeded(
        repoSlug: String,
        effectiveRepoDir: String,
        worktreePath: String
    ) async {
        guard repoSlug == "richardsondx/lean-canadian-law" else { return }
        let fm = FileManager.default
        let mainSrcData = URL(fileURLWithPath: effectiveRepoDir, isDirectory: true)
            .appendingPathComponent("src-data", isDirectory: true)
        let wtSrcData = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent("src-data", isDirectory: true)
        if fm.fileExists(atPath: mainSrcData.path) && !fm.fileExists(atPath: wtSrcData.path) {
            try? fm.createSymbolicLink(at: wtSrcData, withDestinationURL: mainSrcData)
        }
        await ensureLocalGitExclude(entry: "src-data", inWorktree: worktreePath)
    }

    static func seedLakeCacheIfNeeded(
        effectiveRepoDir: String,
        worktreePath: String,
        lakeSeedDirectory: URL? = nil
    ) async {
        let fm = FileManager.default
        let repoLake = URL(fileURLWithPath: effectiveRepoDir, isDirectory: true).appendingPathComponent(".lake", isDirectory: true)
        let repoBuild = repoLake.appendingPathComponent("build", isDirectory: true)
        let srcLake: URL
        if let lakeSeedDirectory,
           fm.fileExists(atPath: lakeSeedDirectory.appendingPathComponent("build", isDirectory: true).path) {
            srcLake = lakeSeedDirectory
        } else if fm.fileExists(atPath: repoBuild.path) {
            srcLake = repoLake
        } else {
            return
        }

        let wtLake = URL(fileURLWithPath: worktreePath, isDirectory: true).appendingPathComponent(".lake", isDirectory: true)
        let wtBuild = wtLake.appendingPathComponent("build", isDirectory: true)
        if !fm.fileExists(atPath: wtBuild.path) {
            if fm.fileExists(atPath: wtLake.path) {
                try? fm.removeItem(at: wtLake)
            }
            let cowRes = await ShellHelper.run(
                executable: "/bin/cp",
                arguments: ["-cR", srcLake.path, wtLake.path],
                timeoutSeconds: 30
            )
            if !cowRes.succeeded {
                try? fm.removeItem(at: wtLake)
                _ = await ShellHelper.run(
                    executable: "/bin/cp",
                    arguments: ["-R", srcLake.path, wtLake.path],
                    timeoutSeconds: 60
                )
            }
        }
        await ensureLocalGitExclude(entry: ".lake", inWorktree: worktreePath)
    }

    static func ensureLocalGitExclude(entry: String, inWorktree worktreePath: String) async {
        let excludeRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", worktreePath, "rev-parse", "--git-path", "info/exclude"],
            timeoutSeconds: 5
        )
        guard excludeRes.succeeded else { return }
        let rel = excludeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rel.isEmpty else { return }
        let excludeURL = rel.hasPrefix("/")
            ? URL(fileURLWithPath: rel, isDirectory: false)
            : URL(fileURLWithPath: worktreePath, isDirectory: true).appendingPathComponent(rel, isDirectory: false)
        try? FileManager.default.createDirectory(at: excludeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = (try? String(contentsOf: excludeURL, encoding: .utf8)) ?? ""
        let lines = existing.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        if !lines.contains(entry) {
            let prefix = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
            let updated = existing + prefix + entry + "\n"
            try? updated.write(to: excludeURL, atomically: true, encoding: .utf8)
        }
    }

    static func writeHandoffFile(markdown: String, inWorktree worktreePath: String) async {
        await ensureLocalGitExclude(entry: RelayHandoff.handoffFileName, inWorktree: worktreePath)
        let handoffURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent(RelayHandoff.handoffFileName, isDirectory: false)
        try? markdown.write(to: handoffURL, atomically: true, encoding: .utf8)
    }

    static func readExistingHandoffFile(inWorktree worktreePath: String) -> String? {
        let handoffURL = URL(fileURLWithPath: worktreePath, isDirectory: true)
            .appendingPathComponent(RelayHandoff.handoffFileName, isDirectory: false)
        return try? String(contentsOf: handoffURL, encoding: .utf8)
    }

    static func availableDiskBytes(at directory: URL) -> Int64? {
        if let vals = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = vals.volumeAvailableCapacityForImportantUsage,
           important > 0 {
            return important
        }
        if let vals = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = vals.volumeAvailableCapacity {
            return Int64(cap)
        }
        return nil
    }

    static func pruneStaleWorktrees(
        repoDirectory: String,
        worktreesDirectory: URL,
        activeWorktreePathsProvider: @escaping @Sendable () async -> Set<String>
    ) async {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repoDirectory), fm.fileExists(atPath: worktreesDirectory.path) else { return }

        let repoLockKey = URL(fileURLWithPath: repoDirectory, isDirectory: true).standardizedFileURL.path
        await RepoPreparationCoordinator.shared.acquire(repoKey: repoLockKey)
        defer {
            Task { await RepoPreparationCoordinator.shared.release(repoKey: repoLockKey) }
        }

        if let items = try? fm.contentsOfDirectory(
            at: worktreesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let candidates: [WorktreeCandidate] = items.compactMap { item in
                guard item.lastPathComponent != "repos" else { return nil }
                guard let vals = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
                      vals.isDirectory == true else {
                    return nil
                }
                return WorktreeCandidate(
                    path: item.path,
                    modifiedAt: vals.contentModificationDate ?? .distantPast
                )
            }
            let availBytes = availableDiskBytes(at: worktreesDirectory)
            let toRemove = await RelayHandoff.selectWorktreesToPrune(
                candidates: candidates,
                activeWorktreePathsProvider: {
                    let live = await activeWorktreePathsProvider()
                    let protected = await RepoPreparationCoordinator.shared.activeProtectedWorktrees()
                    return live.union(protected)
                },
                availableDiskBytes: availBytes
            )
            let normalizedRoot = worktreesDirectory.standardizedFileURL.path
            for path in toRemove {
                _ = await ShellHelper.run(
                    executable: "git",
                    arguments: ["-C", repoDirectory, "worktree", "remove", "--force", path],
                    timeoutSeconds: 20
                )
                if fm.fileExists(atPath: path) {
                    let targetURL = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                    if targetURL.path.hasPrefix(normalizedRoot + "/") && targetURL.lastPathComponent != "repos" {
                        try? fm.removeItem(at: targetURL)
                    }
                }
            }
        }
        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "worktree", "prune"],
            timeoutSeconds: 15
        )
    }

    private static func syncMainAndReadCommitDate(
        repoDirectory: String,
        repoLockKey: String
    ) async -> (updatedHead: Bool, headCommitDate: Date?) {
        await RepoPreparationCoordinator.shared.acquire(repoKey: repoLockKey)
        defer {
            Task { await RepoPreparationCoordinator.shared.release(repoKey: repoLockKey) }
        }

        _ = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "fetch", "upstream"],
            timeoutSeconds: 60
        )

        let statusRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "status", "--porcelain", "--untracked-files=no"],
            timeoutSeconds: 10
        )
        let branchRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "rev-parse", "--abbrev-ref", "HEAD"],
            timeoutSeconds: 10
        )
        var updatedHead = false
        if statusRes.succeeded,
           statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           branchRes.succeeded,
           branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "main" {
            let beforeRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "rev-parse", "HEAD"],
                timeoutSeconds: 5
            )
            _ = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "merge", "--ff-only", "upstream/main"],
                timeoutSeconds: 20
            )
            let afterRes = await ShellHelper.run(
                executable: "git",
                arguments: ["-C", repoDirectory, "rev-parse", "HEAD"],
                timeoutSeconds: 5
            )
            if beforeRes.succeeded, afterRes.succeeded, beforeRes.stdout != afterRes.stdout {
                updatedHead = true
            }
        }

        let dateRes = await ShellHelper.run(
            executable: "git",
            arguments: ["-C", repoDirectory, "show", "-s", "--format=%ct", "HEAD"],
            timeoutSeconds: 5
        )
        let headCommitDate: Date?
        if dateRes.succeeded,
           let epoch = TimeInterval(dateRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) {
            headCommitDate = Date(timeIntervalSince1970: epoch)
        } else {
            headCommitDate = nil
        }
        return (updatedHead, headCommitDate)
    }

    private static func snapshotLakeSeed(from repoDirectory: String, worktreesDirectory: URL) async {
        let fm = FileManager.default
        let srcLake = URL(fileURLWithPath: repoDirectory, isDirectory: true).appendingPathComponent(".lake", isDirectory: true)
        guard fm.fileExists(atPath: srcLake.appendingPathComponent("build/lib/lean/CaLaw.olean", isDirectory: false).path) else {
            return
        }
        if let items = try? fm.contentsOfDirectory(at: worktreesDirectory, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(".lake-seed-tmp-") || item.lastPathComponent.hasPrefix(".lake-seed-old-") {
                try? fm.removeItem(at: item)
            }
        }
        let suffix = String(UUID().uuidString.prefix(8).lowercased())
        let tmpSeed = worktreesDirectory.appendingPathComponent(".lake-seed-tmp-\(suffix)", isDirectory: true)
        let seedURL = worktreesDirectory.appendingPathComponent(".lake-seed", isDirectory: true)
        let oldSeed = worktreesDirectory.appendingPathComponent(".lake-seed-old-\(suffix)", isDirectory: true)

        var copyRes = await ShellHelper.run(
            executable: "/bin/cp",
            arguments: ["-cR", srcLake.path, tmpSeed.path],
            timeoutSeconds: 60
        )
        if !copyRes.succeeded {
            try? fm.removeItem(at: tmpSeed)
            copyRes = await ShellHelper.run(
                executable: "/bin/cp",
                arguments: ["-R", srcLake.path, tmpSeed.path],
                timeoutSeconds: 120
            )
        }
        guard copyRes.succeeded else {
            try? fm.removeItem(at: tmpSeed)
            return
        }
        if fm.fileExists(atPath: seedURL.path) {
            try? fm.moveItem(at: seedURL, to: oldSeed)
        }
        do {
            try fm.moveItem(at: tmpSeed, to: seedURL)
        } catch {
            try? fm.removeItem(at: tmpSeed)
        }
        if fm.fileExists(atPath: oldSeed.path) {
            try? fm.removeItem(at: oldSeed)
        }
    }

    static func maintainRepository(
        repoDirectory: String,
        worktreesDirectory: URL,
        activeWorktreePathsProvider: @escaping @Sendable () async -> Set<String>,
        allowMainSync: Bool = true,
        shimsDirectory: URL? = nil,
        locksDirectory: URL? = nil,
        maxConcurrentLeanProcs: Int = 1,
        leanThreadsPerProcess: Int = 1
    ) async {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repoDirectory) else { return }

        let repoLockKey = URL(fileURLWithPath: repoDirectory, isDirectory: true).standardizedFileURL.path
        if allowMainSync, await RepoPreparationCoordinator.shared.tryBeginMainWarm(repoKey: repoLockKey) {
            defer {
                Task { await RepoPreparationCoordinator.shared.endMainWarm(repoKey: repoLockKey) }
            }
            let syncState = await syncMainAndReadCommitDate(
                repoDirectory: repoDirectory,
                repoLockKey: repoLockKey
            )
            await syncPinnedSourceDataIfNeeded(
                repoDirectory: repoDirectory,
                repoLockKey: repoLockKey,
                activeWorktreePathsProvider: activeWorktreePathsProvider
            )

            // Keep main repo .lake cache + atomic .lake-seed warm so fresh worktrees skip cold rebuilds
            let oleanURL = URL(fileURLWithPath: repoDirectory, isDirectory: true)
                .appendingPathComponent(".lake/build/lib/lean/CaLaw.olean", isDirectory: false)
            let oleanModifiedAt = (try? oleanURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let seedBuildExists = fm.fileExists(
                atPath: worktreesDirectory.appendingPathComponent(".lake-seed/build/lib/lean/CaLaw.olean", isDirectory: false).path
            )

            if HostBuildShims.shouldWarmSharedLakeCache(
                updatedHead: syncState.updatedHead,
                oleanModifiedAt: oleanModifiedAt,
                headCommitDate: syncState.headCommitDate,
                seedExists: seedBuildExists
            ) {
                let needsBuild = syncState.updatedHead
                    || oleanModifiedAt == nil
                    || (syncState.headCommitDate != nil && oleanModifiedAt! < syncState.headCommitDate!)
                var buildSucceeded = !needsBuild
                if needsBuild {
                    if let shimsDirectory,
                       ensureHostShims(
                           shimsDirectory: shimsDirectory,
                           locksDirectory: locksDirectory ?? shimsDirectory.deletingLastPathComponent().appendingPathComponent("locks", isDirectory: true)
                       ) {
                        let effectiveLocks = locksDirectory ?? shimsDirectory.deletingLastPathComponent().appendingPathComponent("locks", isDirectory: true)
                        let basePath = ShellHelper.enrichedEnvironment()["PATH"] ?? ""
                        let extraEnv: [String: String] = [
                            "PATH": shimsDirectory.path + (basePath.isEmpty ? "" : ":\(basePath)"),
                            "LEANLAWBAR_SHIMS_DIR": shimsDirectory.path,
                            "LEANLAWBAR_LAKE_SHIM": shimsDirectory.appendingPathComponent("lake").path,
                            "LEANLAWBAR_LEAN_SHIM": shimsDirectory.appendingPathComponent("lean").path,
                            "LEANLAWBAR_LAKE_LOCK_DIR": effectiveLocks.path,
                            "LEANLAWBAR_MAX_LAKE_BUILDS": "1",
                            "LEANLAWBAR_MAX_LEAN_PROCS": String(min(4, max(1, maxConcurrentLeanProcs))),
                            "LEANLAWBAR_LEAN_THREADS": String(min(4, max(1, leanThreadsPerProcess)))
                        ]
                        let res = await ShellHelper.run(
                            executable: shimsDirectory.appendingPathComponent("lake").path,
                            arguments: ["build", "CaLaw"],
                            workingDirectory: repoDirectory,
                            timeoutSeconds: 3600,
                            extraEnv: extraEnv
                        )
                        buildSucceeded = res.succeeded
                    } else if let realLake = ShellHelper.resolveExecutable(named: "lake") {
                        let res: ShellResult
                        if fm.isExecutableFile(atPath: "/usr/sbin/taskpolicy") && fm.isExecutableFile(atPath: "/usr/bin/nice") {
                            res = await ShellHelper.run(
                                executable: "/usr/sbin/taskpolicy",
                                arguments: ["-b", "-c", "background", "-d", "throttle", "/usr/bin/nice", "-n", "20", realLake, "build", "CaLaw"],
                                workingDirectory: repoDirectory,
                                timeoutSeconds: 3600
                            )
                        } else {
                            res = await ShellHelper.run(
                                executable: realLake,
                                arguments: ["build", "CaLaw"],
                                workingDirectory: repoDirectory,
                                timeoutSeconds: 3600
                            )
                        }
                        buildSucceeded = res.succeeded
                    }
                }
                if buildSucceeded {
                    await snapshotLakeSeed(from: repoDirectory, worktreesDirectory: worktreesDirectory)
                }
            }
        }

        await pruneStaleWorktrees(
            repoDirectory: repoDirectory,
            worktreesDirectory: worktreesDirectory,
            activeWorktreePathsProvider: activeWorktreePathsProvider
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
