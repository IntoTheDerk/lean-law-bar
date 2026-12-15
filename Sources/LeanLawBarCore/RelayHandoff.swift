import Foundation

public enum RelayTriggerReason: String, Codable, Equatable, Sendable {
    case rateLimited
    case timedOut
    case quotaCapReached
    case partialProgressError
    case pausedScaleDown

    public var label: String {
        switch self {
        case .rateLimited: return "Rate limit / quota hit"
        case .timedOut: return "Watchdog timeout"
        case .quotaCapReached: return "Quota reserve / 5h ceiling hit"
        case .partialProgressError: return "Interrupted after partial progress"
        case .pausedScaleDown: return "Paused (concurrency scale-down / checkpoint)"
        }
    }
}

public struct RelayCheckpoint: Equatable, Sendable {
    public var fromProvider: ProviderID
    public var fromModelLabel: String
    public var toProvider: ProviderID
    public var reason: RelayTriggerReason
    public var assignment: WorkAssignment
    public var worktreePath: String
    public var statusShort: String
    public var diffStat: String
    public var aheadCommits: String
    public var recentLogLines: [String]
    public var priorContributors: [ProviderID]
    public var relayHop: Int

    public init(
        fromProvider: ProviderID,
        fromModelLabel: String,
        toProvider: ProviderID,
        reason: RelayTriggerReason,
        assignment: WorkAssignment,
        worktreePath: String,
        statusShort: String,
        diffStat: String,
        aheadCommits: String,
        recentLogLines: [String],
        priorContributors: [ProviderID],
        relayHop: Int
    ) {
        self.fromProvider = fromProvider
        self.fromModelLabel = fromModelLabel
        self.toProvider = toProvider
        self.reason = reason
        self.assignment = assignment
        self.worktreePath = worktreePath
        self.statusShort = statusShort
        self.diffStat = diffStat
        self.aheadCommits = aheadCommits
        self.recentLogLines = recentLogLines
        self.priorContributors = priorContributors
        self.relayHop = relayHop
    }
}

public struct WorktreeCandidate: Equatable, Sendable {
    public var path: String
    public var modifiedAt: Date

    public init(path: String, modifiedAt: Date) {
        self.path = path
        self.modifiedAt = modifiedAt
    }
}

public enum RelayHandoff {
    public static let handoffFileName = ".leanlawbar-handoff.md"

    private static let rateLimitMarkers: [String] = [
        "rate limit",
        "rate_limit",
        "ratelimit",
        "429",
        "too many requests",
        "quota",
        "usage limit",
        "hit your limit",
        "5-hour limit",
        "weekly limit",
        "credit balance",
        "insufficient_quota",
        "overloaded",
        "resource_exhausted",
        "capacity exceeded",
        "exhausted your capacity"
    ]

    public static func looksLikeRateLimitOrQuotaError(summary: String, recentLines: [String]) -> Bool {
        let combined = ([summary] + recentLines.suffix(12)).joined(separator: "\n").lowercased()
        return rateLimitMarkers.contains { combined.contains($0) }
    }

    public static func classifyTrigger(
        succeeded: Bool,
        timedOut: Bool,
        cancelledByUser: Bool,
        summary: String,
        recentLines: [String],
        hasWorktreeProgress: Bool,
        sourcePaceReason: PaceReason?
    ) -> RelayTriggerReason? {
        guard !succeeded, !cancelledByUser else { return nil }
        if looksLikeRateLimitOrQuotaError(summary: summary, recentLines: recentLines) {
            return .rateLimited
        }
        if timedOut {
            return .timedOut
        }
        if sourcePaceReason == .reserveCapReached || sourcePaceReason == .fiveHourWindowHot {
            return .quotaCapReached
        }
        if hasWorktreeProgress {
            return .partialProgressError
        }
        return nil
    }

    public static func excludedFamilies(
        for assignment: WorkAssignment,
        blocks: [RulesBlock],
        judgementQueue: [JudgementQueueItem],
        openFindings: [SiteFindingItem]
    ) -> Set<String> {
        var excluded = Set<String>()
        switch assignment.kind {
        case .crossFamilyJudge:
            if let queueItem = judgementQueue.first(where: { $0.id == assignment.blockID }),
               let wf = normalizedFamily(queueItem.writerFamily) {
                excluded.insert(wf)
            }
            if let block = blocks.first(where: { $0.id == assignment.blockID }) {
                for v in block.verifications where v.layer == nil || v.layer == "rules" {
                    if let f = normalizedFamily(v.who) {
                        excluded.insert(f)
                    }
                }
            }
        case .findingDetermination:
            if let f = openFindings.first(where: {
                $0.id == assignment.blockID || ($0.issueNumber != nil && $0.issueNumber == assignment.findingIssueNumber)
            }), let rf = normalizedFamily(f.reporterFamily) {
                excluded.insert(rf)
            }
        case .adversarialBilingual:
            if let block = blocks.first(where: { $0.id == assignment.blockID }) {
                let verified = Set(block.verifications.compactMap { normalizedFamily($0.who) })
                if verified.count < ProviderID.allCases.count {
                    excluded.formUnion(verified)
                }
            }
        case .prFeedback, .activeClaim, .claimAndEncode, .findingFix, .flawFinding, .provincialBuild, .billLint, .roadmapProposal:
            break
        }
        return excluded
    }

    public static func selectRelayTarget(
        from sourceProvider: ProviderID,
        attemptedProviders: Set<ProviderID>,
        assignment: WorkAssignment,
        config: AppConfig,
        usageSnapshots: [ProviderID: UsageSnapshot],
        paceDecisions: [ProviderID: PaceDecision],
        runningCounts: [ProviderID: Int],
        blocks: [RulesBlock],
        judgementQueue: [JudgementQueueItem],
        openFindings: [SiteFindingItem]
    ) -> ProviderID? {
        let excluded = excludedFamilies(
            for: assignment,
            blocks: blocks,
            judgementQueue: judgementQueue,
            openFindings: openFindings
        )

        var candidates: [(provider: ProviderID, weeklyHeadroom: Double, fiveHour: Double, activeCount: Int)] = []

        for candidate in ProviderID.allCases {
            guard candidate != sourceProvider, !attemptedProviders.contains(candidate) else { continue }
            guard let pcfg = config.providers[candidate], pcfg.enabled else { continue }
            let running = runningCounts[candidate] ?? 0
            guard running < pcfg.maxConcurrentRuns else { continue }
            if usageSnapshots[candidate]?.isFreePlan == true && !pcfg.allowFreePlan {
                continue
            }

            if let fam = normalizedFamily(candidate.modelFamily), excluded.contains(fam) {
                continue
            }

            let snap = usageSnapshots[candidate]
            let burn = snap?.burnPct ?? 0.0
            let reserveCap = max(0.0, 100.0 - pcfg.reserveHeadroomPct)
            let fiveHour = snap?.fiveHourBurnPct ?? 0.0

            if config.masterEnabled {
                guard paceDecisions[candidate]?.canRun == true else { continue }
            } else {
                let overrideActive = pcfg.overrideState.isActive()
                if !overrideActive {
                    guard burn < reserveCap else { continue }
                }
                guard fiveHour < config.autoDragPolicy.maxFiveHourBurnPct else { continue }
            }

            candidates.append((candidate, reserveCap - burn, fiveHour, running))
        }

        return candidates.max { lhs, rhs in
            if abs(lhs.weeklyHeadroom - rhs.weeklyHeadroom) > 0.01 {
                return lhs.weeklyHeadroom < rhs.weeklyHeadroom
            }
            if abs(lhs.fiveHour - rhs.fiveHour) > 0.01 {
                return lhs.fiveHour > rhs.fiveHour
            }
            return lhs.activeCount > rhs.activeCount
        }?.provider
    }

    public static func renderHandoffMarkdown(checkpoint: RelayCheckpoint) -> String {
        let trail = (checkpoint.priorContributors + [checkpoint.toProvider])
            .map(\.displayName)
            .joined(separator: " -> ")
        let statusBlock = checkpoint.statusShort.isEmpty ? "(clean working tree)" : checkpoint.statusShort
        let diffBlock = checkpoint.diffStat.isEmpty ? "(no unstaged diffstat)" : checkpoint.diffStat
        let aheadBlock = checkpoint.aheadCommits.isEmpty ? "(no local commits ahead yet)" : checkpoint.aheadCommits
        let tailBlock = checkpoint.recentLogLines.isEmpty
            ? "(no terminal output captured)"
            : checkpoint.recentLogLines.suffix(15).joined(separator: "\n")

        return """
        # LeanLawBar Cross-Agent Relay Checkpoint (Hop \(checkpoint.relayHop))

        - Assignment: \(checkpoint.assignment.kind.label) (`\(checkpoint.assignment.blockID)`) — \(checkpoint.assignment.blockTitle)
        - Target repo: `\(checkpoint.assignment.targetRepoSlug)`
        - Branch: `\(checkpoint.assignment.branchName)`
        - Previous agent: \(checkpoint.fromProvider.displayName) (\(checkpoint.fromModelLabel))
        - Taking over: \(checkpoint.toProvider.displayName)
        - Relay chain: \(trail)
        - Trigger reason: \(checkpoint.reason.label)

        ## Existing Local Commits Ahead of Base
        ```text
        \(aheadBlock)
        ```

        ## Working Tree Status
        ```text
        \(statusBlock)
        ```

        ## Diff Stat
        ```text
        \(diffBlock)
        ```

        ## Recent Tail Output from \(checkpoint.fromProvider.displayName)
        ```text
        \(tailBlock)
        ```
        """
    }

    /// Renders a local checkpoint briefing when a run is paused or trimmed during scale-down.
    public static func renderPauseCheckpointMarkdown(
        provider: ProviderID,
        modelLabel: String,
        assignment: WorkAssignment,
        worktreePath: String,
        statusShort: String,
        diffStat: String,
        aheadCommits: String,
        recentLogLines: [String],
        reason: String
    ) -> String {
        let statusBlock = statusShort.isEmpty ? "(clean working tree)" : statusShort
        let diffBlock = diffStat.isEmpty ? "(no unstaged diffstat)" : diffStat
        let aheadBlock = aheadCommits.isEmpty ? "(no local commits ahead yet)" : aheadCommits
        let tailBlock = recentLogLines.isEmpty
            ? "(no terminal output captured)"
            : recentLogLines.suffix(15).joined(separator: "\n")

        return """
        # LeanLawBar Paused Run Checkpoint

        - Assignment: \(assignment.kind.label) (`\(assignment.blockID)`) — \(assignment.blockTitle)
        - Target repo: `\(assignment.targetRepoSlug)`
        - Branch: `\(assignment.branchName)`
        - Worktree: `\(worktreePath)`
        - Previous worker: \(provider.displayName) (\(modelLabel))
        - Paused reason: \(reason)

        ## Existing Local Commits Ahead of Base
        ```text
        \(aheadBlock)
        ```

        ## Working Tree Status
        ```text
        \(statusBlock)
        ```

        ## Diff Stat
        ```text
        \(diffBlock)
        ```

        ## Recent Tail Output
        ```text
        \(tailBlock)
        ```

        ## Resume Instructions
        - Inspect `git status`, `git diff`, and commits ahead before redoing completed work.
        - Delete `\(handoffFileName)` once caught up and finish the remaining verification & PR steps cleanly.
        """
    }

    public static func wrapPromptWithRelayContext(
        basePrompt: String,
        checkpoint: RelayCheckpoint
    ) -> String {
        let statusSnippet = checkpoint.statusShort.isEmpty ? "(clean)" : checkpoint.statusShort
        let aheadSnippet = checkpoint.aheadCommits.isEmpty ? "(none)" : checkpoint.aheadCommits
        let tailSnippet = checkpoint.recentLogLines.isEmpty
            ? "(none)"
            : checkpoint.recentLogLines.suffix(8).joined(separator: "\n")

        return """
        CROSS-AGENT RELAY CONTINUATION (Hop \(checkpoint.relayHop)):
        - \(checkpoint.fromProvider.displayName) (\(checkpoint.fromModelLabel)) started this exact task (`\(checkpoint.assignment.blockID)`) and stopped due to: \(checkpoint.reason.label).
        - You are now running in the SAME git worktree (`\(checkpoint.worktreePath)`) with all prior files, drafts, and local commits preserved.
        - Full checkpoint details are saved in local git-excluded `\(handoffFileName)`. Read it if needed, inspect `git status` and `git diff`, verify existing work against the rules instead of redoing completed steps from scratch, delete `\(handoffFileName)` once caught up, and finish cleanly.
        - NEVER leave or commit `\(handoffFileName)` in any commit or PR.

        Prior commits ahead:
        \(aheadSnippet)

        Working tree status:
        \(statusSnippet)

        Last output lines from \(checkpoint.fromProvider.displayName):
        \(tailSnippet)

        --- ORIGINAL ASSIGNMENT PROMPT ---
        \(basePrompt)
        """
    }

    public static func parseExistingWorktreeBranchPath(
        porcelainOutput: String,
        branchName: String,
        insideDirectory: String
    ) -> String? {
        let normalizedRoot = URL(fileURLWithPath: insideDirectory, isDirectory: true).standardizedFileURL.path
        let targetRef = "refs/heads/\(branchName)"
        var currentPath: String?
        var currentBranch: String?

        func matchCurrent() -> String? {
            guard let path = currentPath, let branch = currentBranch, branch == targetRef else {
                return nil
            }
            let normalizedPath = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            return normalizedPath.hasPrefix(normalizedRoot + "/") ? path : nil
        }

        for rawLine in porcelainOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                if let matched = matchCurrent() {
                    return matched
                }
                currentPath = nil
                currentBranch = nil
                continue
            }
            if line.hasPrefix("worktree ") {
                currentPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("branch ") {
                currentBranch = String(line.dropFirst("branch ".count))
            }
        }
        return matchCurrent()
    }

    /// Returns idle worktree paths to prune based on age, max idle count, and available disk space.
    public static func selectWorktreesToPrune(
        candidates: [WorktreeCandidate],
        activeWorktreePaths: Set<String>,
        now: Date = Date(),
        availableDiskBytes: Int64? = nil,
        maxIdleAgeSeconds: TimeInterval = 2 * 3600,
        maxIdleCount: Int = 16,
        lowDiskThresholdBytes: Int64 = 15 * 1024 * 1024 * 1024,
        lowDiskMinAgeSeconds: TimeInterval = 10 * 60
    ) -> [String] {
        let normalizedActive = Set(activeWorktreePaths.map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path
        })
        let idle = candidates.filter { candidate in
            let url = URL(fileURLWithPath: candidate.path, isDirectory: true).standardizedFileURL
            if url.lastPathComponent == "repos" || url.lastPathComponent.hasPrefix(".") { return false }
            return !normalizedActive.contains(url.path)
        }.sorted { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
            return lhs.path < rhs.path
        }

        let isLowDisk = availableDiskBytes.map { $0 < lowDiskThresholdBytes } ?? false
        if isLowDisk {
            return idle.compactMap { candidate in
                now.timeIntervalSince(candidate.modifiedAt) >= lowDiskMinAgeSeconds ? candidate.path : nil
            }
        }

        var keptCount = 0
        var toPrune: [String] = []
        for candidate in idle {
            let age = now.timeIntervalSince(candidate.modifiedAt)
            if age < maxIdleAgeSeconds && keptCount < maxIdleCount {
                keptCount += 1
            } else {
                toPrune.append(candidate.path)
            }
        }
        return toPrune
    }

    /// Async wrapper that fetches active worktree paths at prune time so runs started during warm-up are never pruned.
    public static func selectWorktreesToPrune(
        candidates: [WorktreeCandidate],
        activeWorktreePathsProvider: @Sendable () async -> Set<String>,
        now: Date = Date(),
        availableDiskBytes: Int64? = nil,
        maxIdleAgeSeconds: TimeInterval = 2 * 3600,
        maxIdleCount: Int = 16,
        lowDiskThresholdBytes: Int64 = 15 * 1024 * 1024 * 1024,
        lowDiskMinAgeSeconds: TimeInterval = 10 * 60
    ) async -> [String] {
        let activePaths = await activeWorktreePathsProvider()
        return selectWorktreesToPrune(
            candidates: candidates,
            activeWorktreePaths: activePaths,
            now: now,
            availableDiskBytes: availableDiskBytes,
            maxIdleAgeSeconds: maxIdleAgeSeconds,
            maxIdleCount: maxIdleCount,
            lowDiskThresholdBytes: lowDiskThresholdBytes,
            lowDiskMinAgeSeconds: lowDiskMinAgeSeconds
        )
    }

    /// Returns true only when a clean local branch has zero commits ahead of the base ref and at least one commit behind.
    public static func shouldFastForwardBranchToBase(
        leftRightCountOutput: String,
        isWorktreeClean: Bool = true
    ) -> Bool {
        guard isWorktreeClean else { return false }
        let parts = leftRightCountOutput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
        guard parts.count == 2,
              let behind = Int(parts[0]),
              let ahead = Int(parts[1]) else {
            return false
        }
        return behind > 0 && ahead == 0
    }

    /// Returns the target 40-char commit SHA when `src-data/laws-lois-xml` needs to be synced or cleaned against `docs/source-commit.txt`.
    public static func requiredSourceCommitSync(
        pinnedCommitText: String?,
        currentHead: String?,
        isDirty: Bool
    ) -> String? {
        guard let raw = pinnedCommitText?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              raw.count == 40,
              raw.allSatisfy(\.isHexDigit) else {
            return nil
        }
        let head = currentHead?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if head == raw && !isDirty {
            return nil
        }
        return raw
    }

    private static func normalizedFamily(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return nil }
        if lower.contains("claude") || lower.contains("anthropic") { return "claude" }
        if lower.contains("gemini") || lower.contains("google") { return "gemini" }
        if lower.contains("codex") || lower.contains("openai") || lower.contains("gpt") { return "codex" }
        return nil
    }
}
