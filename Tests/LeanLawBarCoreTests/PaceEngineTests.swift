import Foundation
import LeanLawBarCore
import XCTest

final class PaceEngineTests: XCTestCase {
    func testMasterPausedDefers() {
        let cfg = ProviderConfig.defaultConfig(for: .claude)
        let snap = UsageSnapshot(provider: .claude, burnPct: 10, elapsedPct: 50, source: .localTokenLog, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: false, providerConfig: cfg, usage: snap)
        XCTAssertFalse(decision.canRun)
        XCTAssertEqual(decision.reason, .masterPaused)
    }

    func testUnderPaceAllowsWhenMasterOn() {
        let cfg = ProviderConfig.defaultConfig(for: .gemini)
        let snap = UsageSnapshot(provider: .gemini, burnPct: 24, elapsedPct: 50, fiveHourBurnPct: 15, source: .liveServerQuota, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap)
        XCTAssertTrue(decision.canRun)
        XCTAssertEqual(decision.reason, .underWeeklyPace)
    }

    func testAheadOfPaceDefersWhenUnderPaceRequired() {
        let cfg = ProviderConfig.defaultConfig(for: .codex)
        let snap = UsageSnapshot(provider: .codex, burnPct: 62, elapsedPct: 45, source: .liveServerQuota, detailLine: "ok")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap)
        XCTAssertFalse(decision.canRun)
        XCTAssertEqual(decision.reason, .aheadOfWeeklyPace)
    }

    func testFreeRunAllowsAheadOfPaceUntilReserveCap() {
        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.runOnlyWhenUnderPace = false
        let snapOK = UsageSnapshot(provider: .codex, burnPct: 70, elapsedPct: 40, source: .liveServerQuota, detailLine: "ok")
        let d1 = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapOK)
        XCTAssertTrue(d1.canRun)
        XCTAssertEqual(d1.reason, .freeRunAllowed)

        let snapCap = UsageSnapshot(provider: .codex, burnPct: 86, elapsedPct: 90, source: .liveServerQuota, detailLine: "cap")
        let d2 = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapCap)
        XCTAssertFalse(d2.canRun)
        XCTAssertEqual(d2.reason, .reserveCapReached)
    }

    func testFiveHourHotDefersEvenIfWeeklyUnderPace() {
        let cfg = ProviderConfig.defaultConfig(for: .gemini)
        let snap = UsageSnapshot(provider: .gemini, burnPct: 20, elapsedPct: 70, fiveHourBurnPct: 95, source: .liveServerQuota, detailLine: "hot")
        let decision = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap)
        XCTAssertFalse(decision.canRun)
        XCTAssertEqual(decision.reason, .fiveHourWindowHot)
    }

    func testTimedAndPermanentOverridesBypassLimits() {
        let now = Date()
        var cfg = ProviderConfig.defaultConfig(for: .claude)
        cfg.overrideState = .until(now.addingTimeInterval(3600))
        let snap = UsageSnapshot(provider: .claude, burnPct: 90, elapsedPct: 20, source: .calibratedLocal, detailLine: "high")
        let d1 = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, now: now)
        XCTAssertTrue(d1.canRun)
        XCTAssertEqual(d1.reason, .overrideActive)

        cfg.overrideState = .until(now.addingTimeInterval(-60))
        let d2 = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, now: now)
        XCTAssertFalse(d2.canRun)
        XCTAssertEqual(d2.reason, .reserveCapReached)

        cfg.overrideState = .permanent
        let d3 = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snap, now: now)
        XCTAssertTrue(d3.canRun)
        XCTAssertEqual(d3.reason, .overrideActive)
    }

    func testElapsedPercentFromResetsAt() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let halfLeft = now.addingTimeInterval(PaceEngine.weekSeconds / 2.0)
        let pct = PaceEngine.elapsedPercent(resetsAt: halfLeft, windowSeconds: PaceEngine.weekSeconds, now: now)
        XCTAssertEqual(pct, 50.0, accuracy: 0.01)
    }

    func testActiveWindowOvernightAndWeekendBypass() {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let policy = AutoDragPolicy.forPreset(.nightOwl) // 22:00 -> 08:00, weekends anytime

        // Thursday 2026-12-10 23:30 local -> inside overnight window
        let night = UsageTelemetry.parseISO8601("2026-12-11T06:30:00Z")! // 23:30 MST
        XCTAssertTrue(PaceEngine.isWithinActiveWindow(policy: policy, timeZone: tz, now: night))

        // Thursday 2026-12-10 06:00 local -> inside overnight window
        let early = UsageTelemetry.parseISO8601("2026-12-10T13:00:00Z")! // 06:00 MST
        XCTAssertTrue(PaceEngine.isWithinActiveWindow(policy: policy, timeZone: tz, now: early))

        // Thursday 2026-12-10 14:00 local -> outside window
        let afternoon = UsageTelemetry.parseISO8601("2026-12-10T21:00:00Z")! // 14:00 MST
        XCTAssertFalse(PaceEngine.isWithinActiveWindow(policy: policy, timeZone: tz, now: afternoon))
        let snap = UsageSnapshot(provider: .claude, burnPct: 10, elapsedPct: 50, source: .localTokenLog, detailLine: "ok")
        let d = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: ProviderConfig.defaultConfig(for: .claude),
            usage: snap,
            now: afternoon,
            policy: policy,
            timeZone: tz
        )
        XCTAssertFalse(d.canRun)
        XCTAssertEqual(d.reason, .outsideActiveHours)

        // Saturday 2026-12-12 14:00 local -> allowed via allowWeekendsAnytime
        let satAfternoon = UsageTelemetry.parseISO8601("2026-12-12T21:00:00Z")!
        XCTAssertTrue(PaceEngine.isWithinActiveWindow(policy: policy, timeZone: tz, now: satAfternoon))
    }

    func testEndOfWeekSweepBatteryBackoffAndFiveHourGuard() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var policy = AutoDragPolicy.forPreset(.endOfWeekSweep)
        policy.maxFiveHourBurnPct = 80.0

        let cfg = ProviderConfig.defaultConfig(for: .codex)

        // Within final 12h of reset and burn 88% (> 85% normal reserve cap, < 94% sweep cap) -> ALLOW via sweep
        let snapSweep = UsageSnapshot(
            provider: .codex,
            burnPct: 88,
            elapsedPct: 93,
            resetsAt: now.addingTimeInterval(12 * 3600),
            source: .liveServerQuota,
            detailLine: "ok"
        )
        let dSweep = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapSweep, now: now, policy: policy)
        XCTAssertTrue(dSweep.canRun)
        XCTAssertEqual(dSweep.reason, .endOfWeekSweep)

        // Above endOfWeekMaxBurnPct (94%) -> DEFER
        let snapSweepMaxed = UsageSnapshot(
            provider: .codex,
            burnPct: 95,
            elapsedPct: 95,
            resetsAt: now.addingTimeInterval(12 * 3600),
            source: .liveServerQuota,
            detailLine: "maxed"
        )
        let dMaxed = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapSweepMaxed, now: now, policy: policy)
        XCTAssertFalse(dMaxed.canRun)
        XCTAssertEqual(dMaxed.reason, .reserveCapReached)

        // Outside sweep window (> 24h left) -> normal reserve cap applies
        let snapEarly = UsageSnapshot(
            provider: .codex,
            burnPct: 88,
            elapsedPct: 90,
            resetsAt: now.addingTimeInterval(36 * 3600),
            source: .liveServerQuota,
            detailLine: "early"
        )
        let dEarly = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapEarly, now: now, policy: policy)
        XCTAssertFalse(dEarly.canRun)
        XCTAssertEqual(dEarly.reason, .reserveCapReached)

        // Battery guard
        policy.requireACPower = true
        let snapLow = UsageSnapshot(provider: .codex, burnPct: 10, elapsedPct: 50, fiveHourBurnPct: 20, source: .liveServerQuota, detailLine: "ok")
        let dBatt = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapLow, now: now, policy: policy, onACPower: false)
        XCTAssertFalse(dBatt.canRun)
        XCTAssertEqual(dBatt.reason, .onBatteryPower)

        // Failure backoff
        let dBackoff = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapLow, now: now, policy: policy, onACPower: true, inFailureBackoff: true)
        XCTAssertFalse(dBackoff.canRun)
        XCTAssertEqual(dBackoff.reason, .failureBackoff)

        // Configurable 5h guard (80%)
        policy.requireACPower = false
        let snapFiveHour = UsageSnapshot(provider: .codex, burnPct: 10, elapsedPct: 50, fiveHourBurnPct: 81, source: .liveServerQuota, detailLine: "5h")
        let d5h = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: snapFiveHour, now: now, policy: policy)
        XCTAssertFalse(d5h.canRun)
        XCTAssertEqual(d5h.reason, .fiveHourWindowHot)
    }

    func testFreePlanBlocksEvenWithPermanentOverrideUnlessAllowed() {
        let now = Date()
        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.enabled = true
        cfg.runOnlyWhenUnderPace = false
        cfg.overrideState = .permanent

        let freeSnap = UsageSnapshot(
            provider: .codex,
            burnPct: 7.0,
            elapsedPct: 20.0,
            source: .liveServerQuota,
            detailLine: "Codex Free plan: 7.0% used — skipped",
            measuredAt: now,
            planLabel: "Free",
            isFreePlan: true
        )

        let blocked = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: freeSnap, now: now)
        XCTAssertFalse(blocked.canRun)
        XCTAssertEqual(blocked.reason, .freePlanBlocked)

        cfg.allowFreePlan = true
        let allowed = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: freeSnap, now: now)
        XCTAssertTrue(allowed.canRun)
        XCTAssertEqual(allowed.reason, .overrideActive)
    }

    func testRunwayModeTransitionsAcrossWeeklyFiveHourPaceAndScheduleBoundaries() {
        let now = UsageTelemetry.parseISO8601("2026-12-10T10:00:00Z")!
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.reserveHeadroomPct = 20 // 80% weekly cap
        let policy = AutoDragPolicy.forPreset(.steadyPace) // 5h guard = 82%

        // 1. Plenty of runway -> .normal
        let normalSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 30,
            elapsedPct: 60,
            resetsAt: now.addingTimeInterval(48 * 3600),
            fiveHourBurnPct: 20,
            source: .liveServerQuota,
            detailLine: "normal"
        )
        let dNormal = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: normalSnap, now: now, policy: policy)
        XCTAssertEqual(dNormal.runwayMode, .normal)
        XCTAssertNil(dNormal.runwayReason)

        // 2. Weekly headroom 14% (66% vs 80%) -> .taper
        let taperSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 66,
            elapsedPct: 90,
            resetsAt: now.addingTimeInterval(36 * 3600),
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "taper"
        )
        let dTaper = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: taperSnap, now: now, policy: policy)
        XCTAssertEqual(dTaper.runwayMode, .taper)

        // 3. Weekly headroom 9% (71% vs 80%) -> .wrapUp
        let wrapSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 71,
            elapsedPct: 90,
            resetsAt: now.addingTimeInterval(36 * 3600),
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "wrap"
        )
        let dWrap = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: wrapSnap, now: now, policy: policy)
        XCTAssertEqual(dWrap.runwayMode, .wrapUp)

        // 4. 5h headroom 12% (70% vs 82%) -> .wrapUp
        let fiveHourWrapSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 20,
            elapsedPct: 60,
            resetsAt: now.addingTimeInterval(48 * 3600),
            fiveHourBurnPct: 70,
            source: .liveServerQuota,
            detailLine: "5h"
        )
        let d5h = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: fiveHourWrapSnap, now: now, policy: policy)
        XCTAssertEqual(d5h.runwayMode, .wrapUp)

        // 5. Pace headroom 4% (46% burn vs 50% elapsed) -> .wrapUp
        let paceWrapSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 46,
            elapsedPct: 50,
            resetsAt: now.addingTimeInterval(72 * 3600),
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "pace"
        )
        let dPace = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: paceWrapSnap, now: now, policy: policy)
        XCTAssertEqual(dPace.runwayMode, .wrapUp)
        XCTAssertEqual(dPace.runwayReason, "near weekly pace")

        // 6. Overnight schedule (22:00 -> 08:00 America/Edmonton = UTC-7 in Dec):
        // Thursday 06:45 MST = 13:45 UTC -> 75m left -> .wrapUp
        let tz = TimeZone(identifier: "America/Edmonton")!
        let nightPolicy = AutoDragPolicy.forPreset(.nightOwl)
        let thuLateNight = UsageTelemetry.parseISO8601("2026-12-10T13:45:00Z")!
        let dNightWrap = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: UsageSnapshot(
                provider: .gemini,
                burnPct: 20,
                elapsedPct: 60,
                resetsAt: thuLateNight.addingTimeInterval(48 * 3600),
                fiveHourBurnPct: 10,
                source: .liveServerQuota,
                detailLine: "night"
            ),
            now: thuLateNight,
            policy: nightPolicy,
            timeZone: tz
        )
        XCTAssertEqual(dNightWrap.runwayMode, .wrapUp)
        XCTAssertTrue(dNightWrap.runwayReason?.contains("75m left") == true)

        // Thursday 05:30 MST = 12:30 UTC -> 150m left -> .taper
        let thuMidNight = UsageTelemetry.parseISO8601("2026-12-10T12:30:00Z")!
        let dNightTaper = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: UsageSnapshot(
                provider: .gemini,
                burnPct: 20,
                elapsedPct: 60,
                resetsAt: thuMidNight.addingTimeInterval(48 * 3600),
                fiveHourBurnPct: 10,
                source: .liveServerQuota,
                detailLine: "night-taper"
            ),
            now: thuMidNight,
            policy: nightPolicy,
            timeZone: tz
        )
        XCTAssertEqual(dNightTaper.runwayMode, .taper)

        // Saturday 06:45 MST -> weekend bypass -> .normal
        let satMorning = UsageTelemetry.parseISO8601("2026-12-12T13:45:00Z")!
        let dWeekend = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: UsageSnapshot(
                provider: .gemini,
                burnPct: 20,
                elapsedPct: 60,
                resetsAt: satMorning.addingTimeInterval(48 * 3600),
                fiveHourBurnPct: 10,
                source: .liveServerQuota,
                detailLine: "wknd"
            ),
            now: satMorning,
            policy: nightPolicy,
            timeZone: tz
        )
        XCTAssertEqual(dWeekend.runwayMode, .normal)

        // 7. Override active -> .normal
        var overrideCfg = cfg
        overrideCfg.overrideState = .permanent
        let dOverride = PaceEngine.evaluate(masterEnabled: true, providerConfig: overrideCfg, usage: wrapSnap, now: now, policy: policy)
        XCTAssertEqual(dOverride.runwayMode, .normal)
    }

    func testCloseOutRequestedForcesWrapUpAndBypassesPaceAndActiveHoursWhileRespectingCaps() {
        let now = UsageTelemetry.parseISO8601("2026-12-10T21:00:00Z")! // 14:00 MST (outside 22-08 night window)
        let tz = TimeZone(identifier: "America/Edmonton")!
        var cfg = ProviderConfig.defaultConfig(for: .gemini)
        cfg.reserveHeadroomPct = 20 // 80% weekly reserve cap
        let nightPolicy = AutoDragPolicy.forPreset(.nightOwl)

        // 1. Ahead of weekly pace (60% vs 45%) and outside active hours -> closeOutRequested allows + forces .wrapUp
        let aheadSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 60,
            elapsedPct: 45,
            resetsAt: now.addingTimeInterval(72 * 3600),
            fiveHourBurnPct: 25,
            source: .liveServerQuota,
            detailLine: "ahead"
        )
        let dClose = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: aheadSnap,
            now: now,
            policy: nightPolicy,
            timeZone: tz,
            closeOutRequested: true
        )
        XCTAssertTrue(dClose.canRun)
        XCTAssertEqual(dClose.runwayMode, .wrapUp)
        XCTAssertEqual(dClose.runwayReason, "manual close-out")

        // 2. Above reserve cap (82% vs 80%) -> still blocked even with closeOutRequested
        let overCapSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 82,
            elapsedPct: 90,
            resetsAt: now.addingTimeInterval(48 * 3600),
            fiveHourBurnPct: 10,
            source: .liveServerQuota,
            detailLine: "cap"
        )
        let dOverCap = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: overCapSnap,
            now: now,
            policy: nightPolicy,
            timeZone: tz,
            closeOutRequested: true
        )
        XCTAssertFalse(dOverCap.canRun)
        XCTAssertEqual(dOverCap.reason, .reserveCapReached)

        // 3. 5h window hot (92% >= 85% guard) -> still blocked even with closeOutRequested
        let hot5hSnap = UsageSnapshot(
            provider: .gemini,
            burnPct: 40,
            elapsedPct: 50,
            resetsAt: now.addingTimeInterval(48 * 3600),
            fiveHourBurnPct: 92,
            source: .liveServerQuota,
            detailLine: "hot"
        )
        let dHot = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: hot5hSnap,
            now: now,
            policy: nightPolicy,
            timeZone: tz,
            closeOutRequested: true
        )
        XCTAssertFalse(dHot.canRun)
        XCTAssertEqual(dHot.reason, .fiveHourWindowHot)

        // 4. Override active + closeOutRequested -> runs in .wrapUp ("manual close-out")
        var overrideCfg = cfg
        overrideCfg.overrideState = .permanent
        let dOverride = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: overrideCfg,
            usage: overCapSnap,
            now: now,
            policy: nightPolicy,
            timeZone: tz,
            closeOutRequested: true
        )
        XCTAssertTrue(dOverride.canRun)
        XCTAssertEqual(dOverride.reason, .overrideActive)
        XCTAssertEqual(dOverride.runwayMode, .wrapUp)
        XCTAssertEqual(dOverride.runwayReason, "manual close-out")
    }

    func testCodexCreditBurnAllowsFreePlanUntilExhaustedAndEncodesCompatibly() throws {
        let now = UsageTelemetry.parseISO8601("2026-12-12T18:00:00Z")!
        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.enabled = true
        cfg.reserveHeadroomPct = 0 // burn full credit pool
        cfg.useCreditsOverPlanLimits = true
        cfg.profileHomeOverride = "~/.codex-leanlaw"
        cfg.creditBudgetTotal = 60_000
        cfg.creditStartDate = now.addingTimeInterval(-5 * 86400)
        cfg.creditExpiresAt = now.addingTimeInterval(10 * 86400)

        let activeCreditsSnap = UsageSnapshot(
            provider: .codex,
            burnPct: 25.0,
            elapsedPct: 33.33,
            resetsAt: cfg.creditExpiresAt,
            source: .liveServerQuota,
            detailLine: "Codex Credits: 45,000 / 60,000 cr left",
            measuredAt: now,
            planLabel: "Free + Credits",
            isFreePlan: true,
            hasCredits: true,
            creditsBalance: 45_000,
            creditsExhausted: false,
            isCreditBurnTracking: true
        )
        let dActive = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: activeCreditsSnap, now: now)
        XCTAssertTrue(dActive.canRun)
        XCTAssertEqual(dActive.reason, .underWeeklyPace)
        XCTAssertEqual(dActive.runwayMode, .taper) // 8.33% pace runway -> Conserve

        var nearPaceSnap = activeCreditsSnap
        nearPaceSnap.burnPct = 30.0 // 3.33% <= 5% pace runway -> Wrap-up
        let dNearPace = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: nearPaceSnap, now: now)
        XCTAssertTrue(dNearPace.canRun)
        XCTAssertEqual(dNearPace.runwayMode, .wrapUp)

        // Behind pace with plenty of runway -> normal mode
        let aheadTimeSnap = UsageSnapshot(
            provider: .codex,
            burnPct: 25.0,
            elapsedPct: 60.0,
            resetsAt: cfg.creditExpiresAt,
            source: .liveServerQuota,
            detailLine: "Codex Credits: 45,000 / 60,000 cr left",
            measuredAt: now,
            planLabel: "Free + Credits",
            isFreePlan: true,
            hasCredits: true,
            creditsBalance: 45_000,
            creditsExhausted: false,
            isCreditBurnTracking: true
        )
        let dNormal = PaceEngine.evaluate(masterEnabled: true, providerConfig: cfg, usage: aheadTimeSnap, now: now)
        XCTAssertTrue(dNormal.canRun)
        XCTAssertEqual(dNormal.runwayMode, .normal)

        // Exhausted credits block even with permanent override
        var exhaustedCfg = cfg
        exhaustedCfg.overrideState = .permanent
        let exhaustedSnap = UsageSnapshot(
            provider: .codex,
            burnPct: 100.0,
            elapsedPct: 50.0,
            resetsAt: cfg.creditExpiresAt,
            source: .liveServerQuota,
            detailLine: "Codex credits exhausted",
            measuredAt: now,
            planLabel: "Credits",
            isFreePlan: true,
            hasCredits: false,
            creditsBalance: 0,
            creditsExhausted: true,
            isCreditBurnTracking: true
        )
        let dExhausted = PaceEngine.evaluate(masterEnabled: true, providerConfig: exhaustedCfg, usage: exhaustedSnap, now: now)
        XCTAssertFalse(dExhausted.canRun)
        XCTAssertEqual(dExhausted.reason, .creditsExhausted)

        // Config round-trip & legacy JSON compatibility
        let encoded = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(ProviderConfig.self, from: encoded)
        XCTAssertEqual(decoded.profileHomeOverride, "~/.codex-leanlaw")
        XCTAssertTrue(decoded.useCreditsOverPlanLimits)
        XCTAssertEqual(decoded.creditBudgetTotal, 60_000, accuracy: 0.01)

        let legacyJSON = #"{"enabled":false,"maxConcurrentRuns":1}"#.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(ProviderConfig.self, from: legacyJSON)
        XCTAssertEqual(legacyDecoded.profileHomeOverride, "")
        XCTAssertFalse(legacyDecoded.useCreditsOverPlanLimits)
        XCTAssertEqual(legacyDecoded.creditBudgetTotal, 0.0, accuracy: 0.01)
        XCTAssertNil(legacyDecoded.creditStartDate)
        XCTAssertNil(legacyDecoded.creditExpiresAt)
    }
}
