import Foundation
import LeanLawBarCore
import XCTest

final class UsageTelemetryTests: XCTestCase {
    func testParseAgyUsageJSON() {
        let now = UsageTelemetry.parseISO8601("2026-12-10T16:21:59Z")!
        let json = """
        {
          "conversation_id": "",
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "window": "weekly",
                      "remaining_fraction": 0.765,
                      "reset_time": "2026-12-13T04:06:44Z"
                    },
                    {
                      "id": "gemini-5h",
                      "window": "5h",
                      "remaining_fraction": 0.96,
                      "reset_time": "2026-12-10T20:00:35Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snap = UsageTelemetry.parseAgyUsageJSON(json, now: now)
        XCTAssertNotNil(snap)
        XCTAssertEqual(snap?.provider, .gemini)
        XCTAssertEqual(snap?.source, .liveServerQuota)
        XCTAssertEqual(snap?.burnPct ?? -1, 23.5, accuracy: 0.1)
        XCTAssertEqual(snap?.fiveHourBurnPct ?? -1, 4.0, accuracy: 0.1)
        XCTAssertGreaterThan(snap?.elapsedPct ?? 0, 50.0)
    }

    func testParseCodexRateLimitsCurrentAndExpiredWindow() {
        let jsonl = """
        {"timestamp":"2026-12-09T21:04:23.804Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":67.0,"window_minutes":10080,"resets_at":1797202007}}}}
        """.data(using: .utf8)!

        let parsed = UsageTelemetry.parseCodexRateLimits(fromJSONLData: jsonl)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.usedPercent ?? -1, 67.0, accuracy: 0.01)
        XCTAssertEqual(parsed?.windowMinutes ?? -1, 10080.0, accuracy: 0.01)

        // Verify scanCodexSessions resets to 0% if resetsAt is in the past
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("codex-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try! jsonl.write(to: tmp.appendingPathComponent("rollout.jsonl"))

        let futureNow = Date(timeIntervalSince1970: 1_797_300_000)
        let snap = UsageTelemetry.scanCodexSessions(
            sessionsDir: tmp,
            providerConfig: ProviderConfig.defaultConfig(for: .codex),
            timeZone: .current,
            now: futureNow
        )
        XCTAssertEqual(snap.burnPct, 0.0, accuracy: 0.01)
        XCTAssertEqual(snap.source, .liveServerQuota)
    }

    func testScanClaudeUsageWeightedAndCalibrated() throws {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let now = UsageTelemetry.parseISO8601("2026-12-10T18:00:00Z")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("claude-test-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1,000,000 input + 200,000 output*5 = 2,000,000 weighted tokens
        let jsonl = """
        {"timestamp":"2026-12-09T12:00:00Z","message":{"usage":{"input_tokens":1000000,"output_tokens":200000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}
        {"timestamp":"2026-11-01T12:00:00Z","message":{"usage":{"input_tokens":9999999,"output_tokens":9999999,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}
        """
        try jsonl.write(to: proj.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        var cfg = ProviderConfig.defaultConfig(for: .claude)
        cfg.weeklyBudgetUnits = 20_000_000 // explicit 20M synthetic budget
        let snapUncal = UsageTelemetry.scanClaudeUsage(projectsDir: tmp, providerConfig: cfg, timeZone: tz, now: now, bridgeURL: tmp.appendingPathComponent("missing-bridge.json"))
        XCTAssertEqual(snapUncal.burnPct, 10.0, accuracy: 0.05) // 2M / 20M = 10%
        XCTAssertEqual(snapUncal.source, .localTokenLog)

        let window = PaceEngine.weekWindow(resetWeekday: cfg.resetWeekday, resetHour: cfg.resetHour, timeZone: tz, now: now)
        cfg.reportedUsage = ReportedUsageSnapshot(pct: 40.0, recordedAt: now, weekID: window.weekID, baselineRawUnits: 1_000_000)
        let snapCal = UsageTelemetry.scanClaudeUsage(projectsDir: tmp, providerConfig: cfg, timeZone: tz, now: now, bridgeURL: tmp.appendingPathComponent("missing-bridge.json"))
        XCTAssertEqual(snapCal.burnPct, 45.0, accuracy: 0.05) // 40% + (1M/20M)*100 = 45%
        XCTAssertEqual(snapCal.source, .calibratedLocal)
    }

    func testScanClaudeUsageUsesFreshBridgeAndFallsBackWhenStale() throws {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let now = UsageTelemetry.parseISO8601("2026-12-10T18:00:00Z")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("claude-bridge-test-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let jsonl = """
        {"timestamp":"2026-12-09T12:00:00Z","message":{"usage":{"input_tokens":1000000,"output_tokens":200000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}
        """
        try jsonl.write(to: proj.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let bridgeURL = tmp.appendingPathComponent("claude-usage-bridge.json")
        let freshBridge = """
        {
          "weeklyPercent": 42.5,
          "weeklyResetsAt": "2026-12-14T00:00:00Z",
          "fiveHourPercent": 18.0,
          "updatedAt": "2026-12-10T17:45:00Z",
          "source": "claude-desktop-mcp"
        }
        """
        try freshBridge.write(to: bridgeURL, atomically: true, encoding: .utf8)

        var cfg = ProviderConfig.defaultConfig(for: .claude)
        cfg.weeklyBudgetUnits = 20_000_000
        let liveSnap = UsageTelemetry.scanClaudeUsage(projectsDir: proj, providerConfig: cfg, timeZone: tz, now: now, bridgeURL: bridgeURL)
        XCTAssertEqual(liveSnap.source, .liveServerQuota)
        XCTAssertEqual(liveSnap.burnPct, 42.5, accuracy: 0.01)
        XCTAssertEqual(liveSnap.fiveHourBurnPct ?? -1, 18.0, accuracy: 0.01)

        // Stale (> 3h old) bridge falls back to local token calculation (2M / 20M = 10%)
        let staleBridge = """
        {
          "weeklyPercent": 42.5,
          "weeklyResetsAt": "2026-12-14T00:00:00Z",
          "updatedAt": "2026-12-10T10:00:00Z"
        }
        """
        try staleBridge.write(to: bridgeURL, atomically: true, encoding: .utf8)
        let fallbackSnap = UsageTelemetry.scanClaudeUsage(projectsDir: proj, providerConfig: cfg, timeZone: tz, now: now, bridgeURL: bridgeURL)
        XCTAssertEqual(fallbackSnap.source, .localTokenLog)
        XCTAssertEqual(fallbackSnap.burnPct, 10.0, accuracy: 0.05)
    }

    func testScanClaudeUsageExtractsLivePlanWindowsFromSessionJSONL() throws {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let now = UsageTelemetry.parseISO8601("2026-12-10T17:00:00Z")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("claude-plan-jsonl-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let innerPayload = #"{"plan":{"status":"ok","plan":"Ultra","windows":[{"label":"Weekly · all models","percentUsed":30,"resetsAt":"2026-12-11T09:00:00.126Z"}]}}"#
        let outerObj: [String: Any] = [
            "timestamp": "2026-12-10T16:27:34.222Z",
            "type": "user",
            "message": [
                "role": "user",
                "content": [
                    [
                        "type": "tool_result",
                        "content": [
                            ["type": "text", "text": innerPayload]
                        ]
                    ]
                ]
            ]
        ]
        let lineData = try JSONSerialization.data(withJSONObject: outerObj)
        var fileData = lineData
        fileData.append(Data("\n".utf8))
        try fileData.write(to: proj.appendingPathComponent("session.jsonl"))

        let cfg = ProviderConfig.defaultConfig(for: .claude)
        let snap = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmp,
            providerConfig: cfg,
            timeZone: tz,
            now: now,
            bridgeURL: tmp.appendingPathComponent("missing-bridge.json")
        )
        XCTAssertEqual(snap.source, .liveServerQuota)
        XCTAssertEqual(snap.burnPct, 30.0, accuracy: 0.05)
        XCTAssertGreaterThan(snap.elapsedPct, 85.0)
        XCTAssertTrue(snap.detailLine.contains("Claude Ultra"))

        // Expired reset window resets to 0.0%
        let afterReset = UsageTelemetry.parseISO8601("2026-12-11T10:00:00Z")!
        let resetSnap = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmp,
            providerConfig: cfg,
            timeZone: tz,
            now: afterReset,
            bridgeURL: tmp.appendingPathComponent("missing-bridge.json")
        )
        XCTAssertEqual(resetSnap.source, .liveServerQuota)
        XCTAssertEqual(resetSnap.burnPct, 0.0, accuracy: 0.01)
    }
}
