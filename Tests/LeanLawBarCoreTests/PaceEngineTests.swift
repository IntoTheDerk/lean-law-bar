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
}
