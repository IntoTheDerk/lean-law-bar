import Foundation
import LeanLawBarCore
import XCTest

final class RelayHandoffTests: XCTestCase {
    func testClassifyTriggerRateLimitTimeoutProgressAndUserCancel() {
        XCTAssertNil(RelayHandoff.classifyTrigger(
            succeeded: true,
            timedOut: false,
            cancelledByUser: false,
            summary: "Completed",
            recentLines: [],
            hasWorktreeProgress: true,
            sourcePaceReason: .underWeeklyPace
        ))

        // Never relay if user explicitly clicked Stop
        XCTAssertNil(RelayHandoff.classifyTrigger(
            succeeded: false,
            timedOut: false,
            cancelledByUser: true,
            summary: "HTTP 429 rate limit exceeded",
            recentLines: ["rate limit hit"],
            hasWorktreeProgress: true,
            sourcePaceReason: .reserveCapReached
        ))

        XCTAssertEqual(
            RelayHandoff.classifyTrigger(
                succeeded: false,
                timedOut: false,
                cancelledByUser: false,
                summary: "API Error: 429 Too Many Requests",
                recentLines: ["Hit your 5-hour limit"],
                hasWorktreeProgress: false,
                sourcePaceReason: .underWeeklyPace
            ),
            .rateLimited
        )

        XCTAssertEqual(
            RelayHandoff.classifyTrigger(
                succeeded: false,
                timedOut: true,
                cancelledByUser: false,
                summary: "Timed out after 45m",
                recentLines: [],
                hasWorktreeProgress: false,
                sourcePaceReason: .underWeeklyPace
            ),
            .timedOut
        )

        XCTAssertEqual(
            RelayHandoff.classifyTrigger(
                succeeded: false,
                timedOut: false,
                cancelledByUser: false,
                summary: "Exited 1",
                recentLines: [],
                hasWorktreeProgress: false,
                sourcePaceReason: .reserveCapReached
            ),
            .quotaCapReached
        )

        XCTAssertEqual(
            RelayHandoff.classifyTrigger(
                succeeded: false,
                timedOut: false,
                cancelledByUser: false,
                summary: "Exited 1",
                recentLines: [],
                hasWorktreeProgress: true,
                sourcePaceReason: .underWeeklyPace
            ),
            .partialProgressError
        )
    }

    func testSelectRelayTargetRanksBySpareHeadroomAndEnforcesCrossFamilyRules() {
        var cfg = AppConfig.default()
        cfg.masterEnabled = true

        let snapshots: [ProviderID: UsageSnapshot] = [
            .claude: UsageSnapshot(provider: .claude, burnPct: 86.0, elapsedPct: 70.0, fiveHourBurnPct: 90.0, source: .liveServerQuota, detailLine: ""),
            .gemini: UsageSnapshot(provider: .gemini, burnPct: 45.0, elapsedPct: 70.0, fiveHourBurnPct: 12.0, source: .liveServerQuota, detailLine: ""),
            .codex: UsageSnapshot(provider: .codex, burnPct: 20.0, elapsedPct: 70.0, fiveHourBurnPct: 10.0, source: .liveServerQuota, detailLine: "")
        ]
        let decisions: [ProviderID: PaceDecision] = [
            .claude: PaceDecision(canRun: false, reason: .reserveCapReached, burnPct: 86.0, elapsedPct: 70.0, deltaPct: 16.0, reserveCapPct: 85.0, overrideActive: false),
            .gemini: PaceDecision(canRun: true, reason: .underWeeklyPace, burnPct: 45.0, elapsedPct: 70.0, deltaPct: -25.0, reserveCapPct: 85.0, overrideActive: false),
            .codex: PaceDecision(canRun: true, reason: .underWeeklyPace, burnPct: 20.0, elapsedPct: 70.0, deltaPct: -50.0, reserveCapPct: 85.0, overrideActive: false)
        ]

        // Claim & Encode from Claude -> picks Codex (65% spare headroom vs Gemini's 40%)
        let claimAssign = WorkAssignment(
            kind: .claimAndEncode,
            blockID: "ita-s118",
            blockTitle: "Personal credits",
            reason: "Unclaimed",
            branchName: "feat/ita-s118"
        )
        let targetForClaim = RelayHandoff.selectRelayTarget(
            from: .claude,
            attemptedProviders: [.claude],
            assignment: claimAssign,
            config: cfg,
            usageSnapshots: snapshots,
            paceDecisions: decisions,
            runningCounts: [.claude: 0, .gemini: 0, .codex: 0],
            blocks: [],
            judgementQueue: [],
            openFindings: []
        )
        XCTAssertEqual(targetForClaim, .codex)

        // Cross-family judge where Codex already wrote the block -> must skip Codex and pick Gemini
        let judgeAssign = WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: "pilot-tax",
            blockTitle: "Pilot tax slice",
            reason: "Queue",
            branchName: "judge/pilot-tax"
        )
        let queue = [JudgementQueueItem(id: "pilot-tax", title: "Pilot", writer: "dev", writerFamily: "OpenAI Codex")]
        let targetForJudge = RelayHandoff.selectRelayTarget(
            from: .claude,
            attemptedProviders: [.claude],
            assignment: judgeAssign,
            config: cfg,
            usageSnapshots: snapshots,
            paceDecisions: decisions,
            runningCounts: [.claude: 0, .gemini: 0, .codex: 0],
            blocks: [],
            judgementQueue: queue,
            openFindings: []
        )
        XCTAssertEqual(targetForJudge, .gemini)
    }

    func testWrapPromptAndRenderHandoffMarkdown() {
        let assign = WorkAssignment(
            kind: .activeClaim,
            blockID: "ita-non-refundable-credits",
            blockTitle: "Non-refundable credits",
            reason: "Active claim",
            branchName: "feat/ita-non-refundable-credits"
        )
        let cp = RelayCheckpoint(
            fromProvider: .claude,
            fromModelLabel: "Haiku · Sonnet advisor",
            toProvider: .gemini,
            reason: .rateLimited,
            assignment: assign,
            worktreePath: "/tmp/wt/claude-feat-ita",
            statusShort: " M CaLaw/Fed/IncomeTax/NonRefundable.lean",
            diffStat: " 1 file changed, 42 insertions(+)",
            aheadCommits: "abc1234 Stage 1 draft",
            recentLogLines: ["Checking boundary.py", "API Error: 429 rate limit exceeded"],
            priorContributors: [.claude],
            relayHop: 1
        )
        let md = RelayHandoff.renderHandoffMarkdown(checkpoint: cp)
        XCTAssertTrue(md.contains("Hop 1"))
        XCTAssertTrue(md.contains("Claude -> Gemini (AGY)"))
        XCTAssertTrue(md.contains("Rate limit / quota hit"))
        XCTAssertTrue(md.contains("abc1234 Stage 1 draft"))

        let wrapped = RelayHandoff.wrapPromptWithRelayContext(basePrompt: "BASE_TASK", checkpoint: cp)
        XCTAssertTrue(wrapped.contains("CROSS-AGENT RELAY CONTINUATION (Hop 1)"))
        XCTAssertTrue(wrapped.contains(RelayHandoff.handoffFileName))
        XCTAssertTrue(wrapped.contains("BASE_TASK"))
    }

    func testParseExistingWorktreeBranchPathReusesIdleWorktree() {
        let porcelain = """
        worktree /Users/dev/Documents/GitHub/lean-canadian-law
        HEAD aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        branch refs/heads/main

        worktree /tmp/wt-dir/claude-feat-ita-s118
        HEAD bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
        branch refs/heads/feat/ita-s118
        """
        let matched = RelayHandoff.parseExistingWorktreeBranchPath(
            porcelainOutput: porcelain,
            branchName: "feat/ita-s118",
            insideDirectory: "/tmp/wt-dir"
        )
        XCTAssertEqual(matched, "/tmp/wt-dir/claude-feat-ita-s118")

        let notInside = RelayHandoff.parseExistingWorktreeBranchPath(
            porcelainOutput: porcelain,
            branchName: "main",
            insideDirectory: "/tmp/wt-dir"
        )
        XCTAssertNil(notInside)
    }

    func testAppConfigBackwardCompatibleAutoRelayDefaultTrue() throws {
        let oldJSON = #"{"masterEnabled": false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppConfig.self, from: oldJSON)
        XCTAssertTrue(decoded.autoRelayOnFailure)
    }

    func testSelectRelayTargetSkipsFreePlanStandbyProvider() {
        var cfg = AppConfig.default()
        cfg.masterEnabled = false
        for p in ProviderID.allCases {
            var pc = ProviderConfig.defaultConfig(for: p)
            pc.enabled = true
            pc.reserveHeadroomPct = 15
            cfg.providers[p] = pc
        }
        let snaps: [ProviderID: UsageSnapshot] = [
            .claude: UsageSnapshot(provider: .claude, burnPct: 70, elapsedPct: 90, source: .liveServerQuota, detailLine: ""),
            .codex: UsageSnapshot(provider: .codex, burnPct: 7, elapsedPct: 20, source: .liveServerQuota, detailLine: "Free", planLabel: "Free", isFreePlan: true),
            .gemini: UsageSnapshot(provider: .gemini, burnPct: 50, elapsedPct: 60, source: .liveServerQuota, detailLine: "")
        ]
        let assignment = WorkAssignment(
            kind: .claimAndEncode,
            blockID: "ita-cca",
            blockTitle: "CCA",
            reason: "Open",
            branchName: "claude/ita-cca"
        )
        let target = RelayHandoff.selectRelayTarget(
            from: .claude,
            attemptedProviders: [.claude],
            assignment: assignment,
            config: cfg,
            usageSnapshots: snaps,
            paceDecisions: [:],
            runningCounts: [:],
            blocks: [],
            judgementQueue: [],
            openFindings: []
        )
        XCTAssertEqual(target, .gemini)
    }

    func testSelectWorktreesToPruneRespectsActiveCountAgeAndLowDisk() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let activePath = "/tmp/wt/codex-active"
        let reposPath = "/tmp/wt/repos"
        let seedPath = "/tmp/wt/.lake-seed"
        let recentA = "/tmp/wt/recent-a"
        let recentB = "/tmp/wt/recent-b"
        let recentExcessC = "/tmp/wt/recent-c"
        let oldD = "/tmp/wt/old-d"

        let candidates = [
            WorktreeCandidate(path: activePath, modifiedAt: now.addingTimeInterval(-10 * 3600)),
            WorktreeCandidate(path: reposPath, modifiedAt: now.addingTimeInterval(-20 * 3600)),
            WorktreeCandidate(path: seedPath, modifiedAt: now.addingTimeInterval(-20 * 3600)),
            WorktreeCandidate(path: recentA, modifiedAt: now.addingTimeInterval(-300)),
            WorktreeCandidate(path: recentB, modifiedAt: now.addingTimeInterval(-900)),
            WorktreeCandidate(path: recentExcessC, modifiedAt: now.addingTimeInterval(-1800)),
            WorktreeCandidate(path: oldD, modifiedAt: now.addingTimeInterval(-3 * 3600))
        ]

        // Normal disk: keeps active, repos, and at most maxIdleCount (2) under 2h; prunes excess + >2h
        let normalPrune = Set(RelayHandoff.selectWorktreesToPrune(
            candidates: candidates,
            activeWorktreePaths: [activePath + "/"],
            now: now,
            availableDiskBytes: 50 * 1024 * 1024 * 1024,
            maxIdleAgeSeconds: 2 * 3600,
            maxIdleCount: 2,
            lowDiskThresholdBytes: 15 * 1024 * 1024 * 1024,
            lowDiskMinAgeSeconds: 600
        ))
        XCTAssertFalse(normalPrune.contains(activePath))
        XCTAssertFalse(normalPrune.contains(reposPath))
        XCTAssertFalse(normalPrune.contains(seedPath))
        XCTAssertFalse(normalPrune.contains(recentA))
        XCTAssertFalse(normalPrune.contains(recentB))
        XCTAssertTrue(normalPrune.contains(recentExcessC))
        XCTAssertTrue(normalPrune.contains(oldD))

        // Low disk (< 15 GiB): prunes all idle worktrees aged >= 10 minutes while sparing active and <10m
        let lowDiskPrune = Set(RelayHandoff.selectWorktreesToPrune(
            candidates: candidates,
            activeWorktreePaths: [activePath],
            now: now,
            availableDiskBytes: 2 * 1024 * 1024 * 1024,
            maxIdleAgeSeconds: 2 * 3600,
            maxIdleCount: 16,
            lowDiskThresholdBytes: 15 * 1024 * 1024 * 1024,
            lowDiskMinAgeSeconds: 600
        ))
        XCTAssertFalse(lowDiskPrune.contains(activePath))
        XCTAssertFalse(lowDiskPrune.contains(reposPath))
        XCTAssertFalse(lowDiskPrune.contains(seedPath))
        XCTAssertFalse(lowDiskPrune.contains(recentA)) // 300s < 600s
        XCTAssertTrue(lowDiskPrune.contains(recentB))  // 900s >= 600s
        XCTAssertTrue(lowDiskPrune.contains(recentExcessC))
        XCTAssertTrue(lowDiskPrune.contains(oldD))
    }

    func testSelectWorktreesToPruneQueriesLiveProviderAfterWarmup() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let startedDuringWarmup = "/tmp/wt/codex-started-during-warmup"
        let trulyStale = "/tmp/wt/codex-stale"
        let candidates = [
            WorktreeCandidate(path: startedDuringWarmup, modifiedAt: now.addingTimeInterval(-3 * 3600)),
            WorktreeCandidate(path: trulyStale, modifiedAt: now.addingTimeInterval(-4 * 3600))
        ]

        actor MutableActive {
            var paths: Set<String> = []
            func activate(_ path: String) { paths.insert(path) }
            func snapshot() -> Set<String> { paths }
        }
        let state = MutableActive()
        await state.activate(startedDuringWarmup)

        let prune = Set(await RelayHandoff.selectWorktreesToPrune(
            candidates: candidates,
            activeWorktreePathsProvider: { await state.snapshot() },
            now: now,
            availableDiskBytes: 50 * 1024 * 1024 * 1024
        ))

        XCTAssertFalse(prune.contains(startedDuringWarmup))
        XCTAssertTrue(prune.contains(trulyStale))
    }

    func testShouldFastForwardBranchToBaseOnlyWhenCleanBehindAndZeroAhead() {
        XCTAssertTrue(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "535\t0", isWorktreeClean: true))
        XCTAssertTrue(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "1 0\n", isWorktreeClean: true))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "0\t0", isWorktreeClean: true))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "12\t1", isWorktreeClean: true))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "0\t3", isWorktreeClean: true))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "535\t0", isWorktreeClean: false))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "", isWorktreeClean: true))
        XCTAssertFalse(RelayHandoff.shouldFastForwardBranchToBase(leftRightCountOutput: "bad", isWorktreeClean: true))
    }

    func testRequiredSourceCommitSyncDetectsPinDriftAndDirtyTree() {
        let pin = "855cdfc65207a6906c414e09a77d7f93267c5356"
        let old = "37bd482b1bbcff2da542853f6b14c7cf5b6f836f"
        XCTAssertNil(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: pin, currentHead: pin, isDirty: false))
        XCTAssertNil(RelayHandoff.requiredSourceCommitSync(
            pinnedCommitText: "  \(pin.uppercased())\n",
            currentHead: pin,
            isDirty: false
        ))
        XCTAssertEqual(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: pin, currentHead: old, isDirty: false), pin)
        XCTAssertEqual(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: pin, currentHead: pin, isDirty: true), pin)
        XCTAssertEqual(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: pin, currentHead: nil, isDirty: false), pin)
        XCTAssertNil(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: "", currentHead: old, isDirty: false))
        XCTAssertNil(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: "not-a-sha", currentHead: old, isDirty: false))
        XCTAssertNil(RelayHandoff.requiredSourceCommitSync(pinnedCommitText: "855cdfc6", currentHead: old, isDirty: false))
    }
}
