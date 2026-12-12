import Foundation
import LeanLawBarCore
import XCTest

final class ConcurrencyGovernorTests: XCTestCase {
    private let healthyHost = HostLoadSnapshot(
        loadAvg1m: 2.0,
        logicalCores: 18,
        physicalMemoryGB: 64,
        cpuUsagePct: 14.0,
        memoryUsedPct: 48.0,
        memoryPressureLevel: 1
    )

    func testAutoScaleRampsUpBehindPaceAndCapsAtMaxSlots() {
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.maxConcurrentRuns = 4
        let snap = UsageSnapshot(
            provider: .gemini,
            burnPct: 10,
            elapsedPct: 55,
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "ok"
        )
        let policy = AutoDragPolicy.forPreset(.steadyPace)
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, policy: policy)

        let res = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: snap,
            decision: decision,
            policy: policy,
            autoScaleEnabled: true
        )
        XCTAssertEqual(res.target, 4)
    }

    func testAutoScaleTapersWhenFiveHourOrReserveNearCap() {
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.maxConcurrentRuns = 4
        cfg.reserveHeadroomPct = 15
        let policy = AutoDragPolicy.forPreset(.steadyPace) // 5h guard = 82%

        // 5h burn 72% => only 10% below 82% guard (<15% safety threshold) -> taper to 1
        let warmSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 10,
            elapsedPct: 60,
            fiveHourBurnPct: 72,
            source: .liveServerQuota,
            detailLine: "warm"
        )
        let warmDecision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: warmSnap, policy: policy)
        let warmRes = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: warmSnap,
            decision: warmDecision,
            policy: policy,
            autoScaleEnabled: true
        )
        XCTAssertEqual(warmRes.target, 1)
        XCTAssertTrue(warmRes.reason.contains("5h warm"))

        // Weekly burn 80% with reserve cap 85% -> only 5% weekly headroom (<8%) -> taper to 1
        let capSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 80,
            elapsedPct: 90,
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "near cap"
        )
        let capDecision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: capSnap, policy: policy)
        let capRes = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: capSnap,
            decision: capDecision,
            policy: policy,
            autoScaleEnabled: true
        )
        XCTAssertEqual(capRes.target, 1)
        XCTAssertTrue(capRes.reason.contains("near cap"))
    }

    func testAutoScaleEndOfWeekSweepMaximizesSafely() {
        let now = Date()
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.maxConcurrentRuns = 4
        let policy = AutoDragPolicy.forPreset(.endOfWeekSweep) // 24h sweep up to 94%, 5h guard 88%
        let snap = UsageSnapshot(
            provider: .gemini,
            burnPct: 35,
            elapsedPct: 95,
            resetsAt: now.addingTimeInterval(10 * 3600),
            fiveHourBurnPct: 20,
            source: .liveServerQuota,
            detailLine: "sweep"
        )
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, now: now, policy: policy)
        XCTAssertEqual(decision.reason, .endOfWeekSweep)

        let res = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: snap,
            decision: decision,
            policy: policy,
            autoScaleEnabled: true,
            now: now
        )
        XCTAssertEqual(res.target, 4)
        XCTAssertTrue(res.reason.contains("sweep"))
    }

    func testFreePlanBlockedProducesZeroTargetEvenWithAutoScale() {
        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.maxConcurrentRuns = 4
        cfg.overrideState = .permanent
        let snap = UsageSnapshot(
            provider: .codex,
            burnPct: 0,
            elapsedPct: 60,
            source: .liveServerQuota,
            detailLine: "free",
            planLabel: "Free",
            isFreePlan: true
        )
        let policy = AutoDragPolicy.forPreset(.steadyPace)
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, policy: policy)
        XCTAssertEqual(decision.reason, .freePlanBlocked)

        let res = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .codex,
            providerConfig: cfg,
            usage: snap,
            decision: decision,
            policy: policy,
            autoScaleEnabled: true
        )
        XCTAssertEqual(res.target, 0)
    }

    func testManualModeHonorsExactConfiguredMax() {
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.maxConcurrentRuns = 3
        let snap = UsageSnapshot(provider: .gemini, burnPct: 48, elapsedPct: 50, source: .liveServerQuota, detailLine: "ok")
        let policy = AutoDragPolicy.forPreset(.steadyPace)
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, policy: policy)

        let res = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: snap,
            decision: decision,
            policy: policy,
            autoScaleEnabled: false
        )
        XCTAssertEqual(res.target, 3)
    }

    func testHighLoadAvgWithLowCPUDoesNotFalseThrottle() {
        var config = AppConfig.default()
        config.masterEnabled = true
        config.maxConcurrentProviders = 4
        config.hostLoadGuardEnabled = true
        config.maxHostCPUPct = 75.0
        config.providers[.gemini]?.enabled = true
        config.providers[.gemini]?.maxConcurrentRuns = 4

        let snap = UsageSnapshot(provider: .gemini, burnPct: 10, elapsedPct: 60, source: .liveServerQuota, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.gemini]!, usage: snap)

        // Sleeping Electron threads inflate loadAvg1m to 18.35 while real CPU is only 15% and RAM is 68%
        let sleepyHighLoadHost = HostLoadSnapshot(
            loadAvg1m: 18.35,
            logicalCores: 18,
            physicalMemoryGB: 64,
            cpuUsagePct: 15.0,
            memoryUsedPct: 68.0,
            memoryPressureLevel: 1
        )
        let plan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: sleepyHighLoadHost,
            activeRuns: []
        )

        XCTAssertEqual(plan.hostThrottleLevel, .none)
        XCTAssertFalse(plan.hostThrottled)
        XCTAssertNil(plan.hostLoadReason)

        let planned = ConcurrencyGovernor.planLaunches(
            plan: plan,
            pendingStartsByProvider: [:],
            cooldownReadyProviders: Set(ProviderID.allCases)
        )
        XCTAssertEqual(planned[.gemini], 4)
    }

    func testSoftAndCriticalCPUThrottlesStepDownIntelligently() {
        var config = AppConfig.default()
        config.masterEnabled = true
        config.maxConcurrentProviders = 4
        config.hostLoadGuardEnabled = true
        config.maxHostCPUPct = 75.0
        config.providers[.gemini]?.enabled = true
        config.providers[.gemini]?.maxConcurrentRuns = 4

        let snap = UsageSnapshot(provider: .gemini, burnPct: 10, elapsedPct: 60, source: .liveServerQuota, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.gemini]!, usage: snap)

        let base = Date()
        let r1 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-300))
        let r2 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-180))
        let r3 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-60))

        // CPU at 80% (> 75% budget): soft throttle steps 3 active -> 2 (newest r3 drains) & blocks new launches
        let softHost = HostLoadSnapshot(
            loadAvg1m: 12.0,
            logicalCores: 18,
            physicalMemoryGB: 64,
            cpuUsagePct: 80.0,
            memoryUsedPct: 65.0,
            memoryPressureLevel: 1
        )
        let softPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: softHost,
            activeRuns: [r1, r2, r3]
        )
        XCTAssertEqual(softPlan.hostThrottleLevel, .soft)
        XCTAssertTrue(softPlan.hostThrottled)
        XCTAssertEqual(softPlan.effectiveGlobalTarget, 2)
        XCTAssertEqual(softPlan.drainingRunIDs, Set([r3.id]))
        XCTAssertFalse(softPlan.autoTrimRecommended)

        // Critical RAM pressure + 92% CPU: critical throttle steps down aggressively & recommends auto-trim
        let criticalHost = HostLoadSnapshot(
            loadAvg1m: 24.0,
            logicalCores: 18,
            physicalMemoryGB: 64,
            cpuUsagePct: 92.0,
            memoryUsedPct: 91.0,
            memoryPressureLevel: 4
        )
        let criticalPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: criticalHost,
            activeRuns: [r1, r2, r3]
        )
        XCTAssertEqual(criticalPlan.hostThrottleLevel, .critical)
        XCTAssertTrue(criticalPlan.autoTrimRecommended)
        XCTAssertEqual(criticalPlan.effectiveGlobalTarget, 1)
        XCTAssertEqual(criticalPlan.drainingRunIDs, Set([r2.id, r3.id]))

        // Recovery hysteresis: dropping to 70% (<75% but >= 75%-8% = 67%) keeps wasHostThrottled held without draining r1
        let coolingHost = HostLoadSnapshot(
            loadAvg1m: 8.0,
            logicalCores: 18,
            physicalMemoryGB: 64,
            cpuUsagePct: 70.0,
            memoryUsedPct: 60.0,
            memoryPressureLevel: 1
        )
        let hysteresisPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: coolingHost,
            activeRuns: [r1],
            wasHostThrottled: true
        )
        XCTAssertTrue(hysteresisPlan.hostThrottled)
        XCTAssertFalse(hysteresisPlan.isDraining)

        // Once CPU settles below 67% (e.g., 64%), throttle clears and launches resume
        let clearHost = HostLoadSnapshot(
            loadAvg1m: 5.0,
            logicalCores: 18,
            physicalMemoryGB: 64,
            cpuUsagePct: 64.0,
            memoryUsedPct: 60.0,
            memoryPressureLevel: 1
        )
        let clearPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: clearHost,
            activeRuns: [r1],
            wasHostThrottled: true
        )
        XCTAssertFalse(clearPlan.hostThrottled)
        let launches = ConcurrencyGovernor.planLaunches(
            plan: clearPlan,
            pendingStartsByProvider: [:],
            cooldownReadyProviders: Set(ProviderID.allCases)
        )
        XCTAssertEqual(launches[.gemini], 3)
    }

    func testConfigurableHostBudgetsRespectCustomThresholds() {
        var config = AppConfig.default()
        config.masterEnabled = true
        config.maxConcurrentProviders = 3
        config.hostLoadGuardEnabled = true
        config.maxHostCPUPct = 60.0
        config.providers[.gemini]?.enabled = true
        config.providers[.gemini]?.maxConcurrentRuns = 3

        let snap = UsageSnapshot(provider: .gemini, burnPct: 10, elapsedPct: 60, source: .liveServerQuota, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.gemini]!, usage: snap)
        let midHost = HostLoadSnapshot(loadAvg1m: 4.0, logicalCores: 18, physicalMemoryGB: 64, cpuUsagePct: 65.0, memoryUsedPct: 50.0)

        let strictPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: midHost,
            activeRuns: []
        )
        XCTAssertTrue(strictPlan.hostThrottled)

        config.maxHostCPUPct = 85.0
        let relaxedPlan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: snap],
            paceDecisions: [.gemini: decision],
            hostMetrics: midHost,
            activeRuns: []
        )
        XCTAssertFalse(relaxedPlan.hostThrottled)
    }

    func testGracefulScaleDownMarksNewestExcessRunsDraining() {
        let base = Date()
        let g1 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-300))
        let g2 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-180))
        let g3 = ActiveRunDescriptor(id: UUID(), provider: .gemini, startedAt: base.addingTimeInterval(-60))
        let c1 = ActiveRunDescriptor(id: UUID(), provider: .claude, startedAt: base.addingTimeInterval(-240))

        // Provider cap reduces Gemini from 3 -> 2 (g3 newest should drain), then global cap 2 drains newest of remaining [g1(-300), c1(-240), g2(-180)] => g2
        let draining = ConcurrencyGovernor.computeDrainingRunIDs(
            activeRuns: [g1, g2, g3, c1],
            globalCap: 2,
            providerCaps: [.gemini: 2, .claude: 1, .codex: 1]
        )
        XCTAssertEqual(draining, Set([g3.id, g2.id]))
    }

    func testRenderPauseCheckpointMarkdownIncludesBranchAndStatus() {
        let assignment = WorkAssignment(
            kind: .claimAndEncode,
            blockID: "ita-small-business",
            blockTitle: "Small business deduction",
            reason: "Ready",
            branchName: "codex/ita-small-business"
        )
        let md = RelayHandoff.renderPauseCheckpointMarkdown(
            provider: .gemini,
            modelLabel: "Hydrogen + Neon",
            assignment: assignment,
            worktreePath: "/tmp/wt",
            statusShort: "M tools/rules_ita-small-business.py",
            diffStat: "tools/rules_ita-small-business.py | 42 +++",
            aheadCommits: "abc1234 draft rules",
            recentLogLines: ["lake build passed"],
            reason: "Scaled down / checkpointed by user"
        )
        XCTAssertTrue(md.contains("LeanLawBar Paused Run Checkpoint"))
        XCTAssertTrue(md.contains("ita-small-business"))
        XCTAssertTrue(md.contains("Scaled down / checkpointed by user"))
        XCTAssertTrue(md.contains("abc1234 draft rules"))
    }

    func testAppConfigBackwardCompatibleDecodeDefaults() throws {
        let legacyJSON = """
        {
          "masterEnabled": true,
          "runIntervalMinutes": 30,
          "maxConcurrentProviders": 3
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let cfg = try decoder.decode(AppConfig.self, from: legacyJSON)
        XCTAssertTrue(cfg.masterEnabled)
        XCTAssertEqual(cfg.maxConcurrentProviders, 3)
        XCTAssertTrue(cfg.autoScaleConcurrency)
        XCTAssertTrue(cfg.hostLoadGuardEnabled)
        XCTAssertEqual(cfg.maxHostCPUPct, 75.0)
        XCTAssertEqual(cfg.maxHostMemoryPct, 85.0)
        XCTAssertEqual(cfg.maxConcurrentLakeBuilds, 1)
    }

    func testPlanLaunchesRespectsHealthyHostAndGlobalCap() {
        var config = AppConfig.default()
        config.masterEnabled = true
        config.maxConcurrentProviders = 3
        config.autoScaleConcurrency = false
        config.providers[.gemini]?.enabled = true
        config.providers[.gemini]?.maxConcurrentRuns = 2
        config.providers[.claude]?.enabled = true
        config.providers[.claude]?.maxConcurrentRuns = 2
        config.providers[.codex]?.enabled = false

        let gSnap = UsageSnapshot(provider: .gemini, burnPct: 10, elapsedPct: 50, source: .liveServerQuota, detailLine: "ok")
        let cSnap = UsageSnapshot(provider: .claude, burnPct: 10, elapsedPct: 50, source: .localTokenLog, detailLine: "ok")
        let decisions: [ProviderID: PaceDecision] = [
            .gemini: PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.gemini]!, usage: gSnap),
            .claude: PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.claude]!, usage: cSnap),
            .codex: PaceEngine.evaluate(masterEnabled: true, providerConfig: config.providers[.codex]!, usage: cSnap)
        ]

        let plan = ConcurrencyGovernor.evaluate(
            config: config,
            usageSnapshots: [.gemini: gSnap, .claude: cSnap],
            paceDecisions: decisions,
            hostMetrics: healthyHost,
            activeRuns: []
        )
        let launches = ConcurrencyGovernor.planLaunches(
            plan: plan,
            pendingStartsByProvider: [:],
            cooldownReadyProviders: Set(ProviderID.allCases)
        )
        XCTAssertEqual(launches.values.reduce(0, +), 3)
        XCTAssertLessThanOrEqual(launches[.gemini] ?? 0, 2)
        XCTAssertLessThanOrEqual(launches[.claude] ?? 0, 2)
        XCTAssertNil(launches[.codex])
    }

    func testEndOfWeekSweepWithLowRemainingQuotaTapersToSingleWorkerAndWrapUp() {
        let now = Date()
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.maxConcurrentRuns = 4
        var policy = AutoDragPolicy.forPreset(.steadyPace) // endOfWeekMaxBurnPct = 90.0
        policy.endOfWeekSweepEnabled = true
        policy.endOfWeekSweepHours = 24

        // 81% burned vs 90% sweep cap (9% left) with 21h to reset -> .wrapUp & 1 worker
        let snapWrap = UsageSnapshot(
            provider: .gemini,
            burnPct: 81.0,
            elapsedPct: 87.5,
            resetsAt: now.addingTimeInterval(21 * 3600),
            fiveHourBurnPct: 2.0,
            source: .liveServerQuota,
            detailLine: "late sweep"
        )
        let dWrap = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapWrap, now: now, policy: policy)
        XCTAssertEqual(dWrap.reason, .endOfWeekSweep)
        XCTAssertEqual(dWrap.runwayMode, .wrapUp)
        let resWrap = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: snapWrap,
            decision: dWrap,
            policy: policy,
            autoScaleEnabled: true,
            now: now
        )
        XCTAssertEqual(resWrap.target, 1)

        // 76% burned vs 90% sweep cap (14% left) with 23h to reset -> urgency=1 -> 1 worker (not forced to 2)
        let snapTaper = UsageSnapshot(
            provider: .gemini,
            burnPct: 76.0,
            elapsedPct: 86.3,
            resetsAt: now.addingTimeInterval(23 * 3600),
            fiveHourBurnPct: 2.0,
            source: .liveServerQuota,
            detailLine: "sweep conserve"
        )
        let dTaper = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapTaper, now: now, policy: policy)
        XCTAssertEqual(dTaper.reason, .endOfWeekSweep)
        XCTAssertEqual(dTaper.runwayMode, .taper)
        let resTaper = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .gemini,
            providerConfig: cfg,
            usage: snapTaper,
            decision: dTaper,
            policy: policy,
            autoScaleEnabled: true,
            now: now
        )
        XCTAssertEqual(resTaper.target, 1)
    }

    func testUsingCreditsScalesToMaxConfiguredWorkersAndRespectsWrapUp() {
        let now = Date()
        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.enabled = true
        cfg.maxConcurrentRuns = 4
        let policy = AutoDragPolicy.forPreset(.steadyPace)
        let snap = UsageSnapshot(
            provider: .codex,
            burnPct: 0.0,
            elapsedPct: 0.0,
            source: .liveServerQuota,
            detailLine: "Codex Credits: 60,000 cr remaining",
            measuredAt: now,
            planLabel: "Free + Credits",
            isFreePlan: true,
            hasCredits: true,
            creditsBalance: 60_000,
            creditsExhausted: false,
            isCreditBurnTracking: true
        )

        let dNormal = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, now: now, policy: policy)
        XCTAssertEqual(dNormal.reason, .usingCredits)
        let targetNormal = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .codex,
            providerConfig: cfg,
            usage: snap,
            decision: dNormal,
            policy: policy,
            autoScaleEnabled: true,
            now: now
        )
        XCTAssertEqual(targetNormal.target, 4)

        let dWrap = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: snap,
            now: now,
            policy: policy,
            closeOutRequested: true
        )
        let targetWrap = ConcurrencyGovernor.effectiveProviderTarget(
            provider: .codex,
            providerConfig: cfg,
            usage: snap,
            decision: dWrap,
            policy: policy,
            autoScaleEnabled: true,
            now: now
        )
        XCTAssertEqual(targetWrap.target, 1)
    }
}
