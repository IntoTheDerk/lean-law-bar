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
}
