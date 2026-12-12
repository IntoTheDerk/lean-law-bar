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

    func testScanClaudeUsageIgnoresSubagentFloodingAndApiRequestBlobReplays() throws {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let now = UsageTelemetry.parseISO8601("2026-12-10T17:40:00Z")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("claude-subagent-flood-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("proj1", isDirectory: true)
        let subWf = proj.appendingPathComponent("session-oldest/subagents/workflows/wf_1", isDirectory: true)
        try FileManager.default.createDirectory(at: subWf, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let oldUserLine = try JSONSerialization.data(withJSONObject: [
            "timestamp": "2026-12-10T17:19:00.000Z",
            "type": "user",
            "message": [
                "role": "user",
                "content": [[
                    "type": "tool_result",
                    "content": [["type": "text", "text": #"{"plan":{"status":"ok","plan":"Ultra","windows":[{"label":"Weekly · all models","percentUsed":38,"resetsAt":"2026-12-11T09:00:00.399Z"}]}}"#]]
                ]]
            ]
        ])
        let replayBlobLine = try JSONSerialization.data(withJSONObject: [
            "type": "api-request-blob",
            "sessionId": "session-old",
            "message": [
                "role": "user",
                "content": [[
                    "type": "tool_result",
                    "content": [["type": "text", "text": #"{"plan":{"status":"ok","plan":"Ultra","windows":[{"label":"Weekly · all models","percentUsed":38,"resetsAt":"2026-12-11T09:00:00.399Z"}]}}"#]]
                ]]
            ]
        ])
        var oldSessionData = oldUserLine
        oldSessionData.append(Data("\n".utf8))
        oldSessionData.append(replayBlobLine)
        oldSessionData.append(Data("\n".utf8))
        let oldSessionURL = proj.appendingPathComponent("session-old-replay.jsonl")
        try oldSessionData.write(to: oldSessionURL)

        let newestSessionURL = proj.appendingPathComponent("session-newest.jsonl")
        let newestUserLine = try JSONSerialization.data(withJSONObject: [
            "timestamp": "2026-12-10T17:31:55.205Z",
            "type": "user",
            "message": [
                "role": "user",
                "content": [[
                    "type": "tool_result",
                    "content": [["type": "text", "text": #"{"plan":{"status":"ok","plan":"Ultra","windows":[{"label":"Weekly · all models","percentUsed":39,"resetsAt":"2026-12-11T09:00:00.125Z"}]}}"#]]
                ]]
            ]
        ])
        var newestSessionData = newestUserLine
        newestSessionData.append(Data("\n".utf8))
        try newestSessionData.write(to: newestSessionURL)

        // Make the older replay file have a slightly newer mtime than the newest session file
        let fm = FileManager.default
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30)], ofItemAtPath: newestSessionURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-10)], ofItemAtPath: oldSessionURL.path)

        // Create 40 newer subagent files that would overflow prefix(30) if not skipped
        let dummySub = Data(#"{"timestamp":"2026-12-10T17:39:00Z","message":{"usage":{"input_tokens":50000,"output_tokens":5000}}}"#.utf8) + Data("\n".utf8)
        for i in 1...40 {
            let subFile = subWf.appendingPathComponent(String(format: "agent-%02d.jsonl", i))
            try dummySub.write(to: subFile)
            try fm.setAttributes([.modificationDate: now], ofItemAtPath: subFile.path)
        }

        let cfg = ProviderConfig.defaultConfig(for: .claude)
        let snap = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmp,
            providerConfig: cfg,
            timeZone: tz,
            now: now,
            bridgeURL: tmp.appendingPathComponent("missing-bridge.json")
        )
        XCTAssertEqual(snap.source, .liveServerQuota)
        XCTAssertEqual(snap.burnPct, 39.0, accuracy: 0.1)
    }

    func testParseAndMergeClaudeCachedUsageUtilization() throws {
        let tz = TimeZone(identifier: "America/Edmonton")!
        let now = UsageTelemetry.parseISO8601("2026-12-10T18:00:00Z")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("claude-cached-util-\(UUID().uuidString)")
        let proj = tmp.appendingPathComponent("proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let activeCfgURL = tmp.appendingPathComponent("claude-active.json")
        let activeJSON = """
        {
          "cachedUsageUtilization": {
            "fetchedAtMs": 1796925000000,
            "utilization": {
              "five_hour": {
                "utilization": 22,
                "resets_at": "2026-12-10T21:00:00.000000+00:00"
              },
              "seven_day": {
                "utilization": 41,
                "resets_at": "2026-12-11T09:00:00.460081+00:00"
              }
            }
          }
        }
        """.data(using: .utf8)!
        try activeJSON.write(to: activeCfgURL)

        let parsed = UsageTelemetry.parseClaudeCachedUsageUtilization(activeJSON)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.weeklyPercent ?? -1, 41.0, accuracy: 0.01)
        XCTAssertEqual(parsed?.fiveHourPercent ?? -1, 22.0, accuracy: 0.01)

        var cfg = ProviderConfig.defaultConfig(for: .claude)
        cfg.weeklyBudgetUnits = 20_000_000
        let snapActive = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmp,
            providerConfig: cfg,
            timeZone: tz,
            now: now,
            bridgeURL: tmp.appendingPathComponent("missing-bridge.json"),
            claudeConfigURL: activeCfgURL
        )
        XCTAssertEqual(snapActive.source, .liveServerQuota)
        XCTAssertEqual(snapActive.burnPct, 41.0, accuracy: 0.05)
        XCTAssertEqual(snapActive.fiveHourBurnPct ?? -1, 22.0, accuracy: 0.05)

        // Old (>7d expired) cachedUsageUtilization must be ignored rather than forcing a 0% reset
        let staleCfgURL = tmp.appendingPathComponent("claude-stale.json")
        let staleJSON = """
        {
          "cachedUsageUtilization": {
            "fetchedAtMs": 1795552899540,
            "utilization": {
              "seven_day": {
                "utilization": 5,
                "resets_at": "2026-11-27T09:00:00.460081+00:00"
              }
            }
          }
        }
        """.data(using: .utf8)!
        try staleJSON.write(to: staleCfgURL)

        let sessionTokens = Data(#"{"timestamp":"2026-12-09T12:00:00Z","message":{"usage":{"input_tokens":1000000,"output_tokens":200000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}"#.utf8) + Data("\n".utf8)
        try sessionTokens.write(to: proj.appendingPathComponent("session.jsonl"))

        let snapStale = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmp,
            providerConfig: cfg,
            timeZone: tz,
            now: now,
            bridgeURL: tmp.appendingPathComponent("missing-bridge.json"),
            claudeConfigURL: staleCfgURL
        )
        XCTAssertEqual(snapStale.source, .localTokenLog)
        XCTAssertEqual(snapStale.burnPct, 10.0, accuracy: 0.05)
    }

    private func makeDummyJWT(authClaims: [String: Any]) throws -> String {
        let header = Data(#"{"alg":"none"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payloadObj: [String: Any] = ["https://api.openai.com/auth": authClaims]
        let payloadData = try JSONSerialization.data(withJSONObject: payloadObj)
        let payload = payloadData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(header).\(payload).sig"
    }

    func testCodexPlanDetectionFreePaidAndExpiredAuth() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let tz = TimeZone(secondsFromGMT: 0)!
        let futureReset = Int(now.timeIntervalSince1970) + 86400 * 20

        // 1. JSONL with plan_type: "free" (30d window) -> isFreePlan = true, planLabel = "Free"
        let freeSessionJSONL = """
        {"timestamp":"2026-12-10T10:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":7.0,"window_minutes":43200,"resets_at":\(futureReset)},"plan_type":"free"}}}
        """
        let tmpFree = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlaw-codex-free-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpFree, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpFree) }
        try freeSessionJSONL.write(to: tmpFree.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)

        let snapFree = UsageTelemetry.scanCodexSessions(
            sessionsDir: tmpFree,
            providerConfig: ProviderConfig.defaultConfig(for: .codex),
            timeZone: tz,
            now: now
        )
        XCTAssertTrue(snapFree.isFreePlan)
        XCTAssertEqual(snapFree.planLabel, "Free")
        XCTAssertTrue(snapFree.detailLine.contains("Free plan"))

        // 2. JSONL with plan_type: "promax" -> isFreePlan = false, planLabel = "Pro Max"
        let paidSessionJSONL = """
        {"timestamp":"2026-12-10T10:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":67.0,"window_minutes":10080,"resets_at":\(futureReset)},"plan_type":"promax"}}}
        """
        let tmpPaid = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlaw-codex-paid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpPaid, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpPaid) }
        let sessionURL = tmpPaid.appendingPathComponent("s1.jsonl")
        try paidSessionJSONL.write(to: sessionURL, atomically: true, encoding: .utf8)

        let snapPaid = UsageTelemetry.scanCodexSessions(
            sessionsDir: tmpPaid,
            providerConfig: ProviderConfig.defaultConfig(for: .codex),
            timeZone: tz,
            now: now
        )
        XCTAssertFalse(snapPaid.isFreePlan)
        XCTAssertEqual(snapPaid.planLabel, "Pro Max")

        // 3. Stale paid session + free/expired auth.json -> isFreePlan = true
        let expiredJWT = try makeDummyJWT(authClaims: [
            "chatgpt_plan_type": "free",
            "chatgpt_subscription_active_until": "2026-12-10T09:00:00Z"
        ])
        let authObj: [String: Any] = ["auth_mode": "chatgpt", "tokens": ["id_token": expiredJWT]]
        let authData = try JSONSerialization.data(withJSONObject: authObj)
        let authParsed = UsageTelemetry.parseCodexAuthPlan(authData, now: now)
        XCTAssertEqual(authParsed?.planType, "free")
        XCTAssertEqual(authParsed?.isFreeOrExpired, true)

        let authURL = tmpPaid.appendingPathComponent("auth.json")
        try authData.write(to: authURL)
        let snapDowngraded = UsageTelemetry.scanCodexSessions(
            sessionsDir: tmpPaid,
            authURL: authURL,
            providerConfig: ProviderConfig.defaultConfig(for: .codex),
            timeZone: tz,
            now: now
        )
        XCTAssertTrue(snapDowngraded.isFreePlan)
        XCTAssertEqual(snapDowngraded.planLabel, "Free")

        // 4. API key auth mode is treated as paid (not free)
        let apiKeyData = try JSONSerialization.data(withJSONObject: ["auth_mode": "api_key", "OPENAI_API_KEY": "sk-test"])
        let apiPlan = UsageTelemetry.parseCodexAuthPlan(apiKeyData, now: now)
        XCTAssertEqual(apiPlan?.isFreeOrExpired, false)
        XCTAssertEqual(apiPlan?.planType, "API Key")
    }

    func testParseClaudeConfigPlanFreeVsUltra() throws {
        let freeCfg = #"{"oauthAccount":{"planDisplayName":"Free","organizationType":"free","billingType":"free"}}"#
            .data(using: .utf8)!
        let freeParsed = UsageTelemetry.parseClaudeConfigPlan(freeCfg)
        XCTAssertEqual(freeParsed?.isFree, true)
        XCTAssertEqual(freeParsed?.planName, "Free")

        let ultraCfg = #"{"oauthAccount":{"planDisplayName":"Ultra","organizationType":"claude_max","billingType":"stripe_subscription"}}"#
            .data(using: .utf8)!
        let ultraParsed = UsageTelemetry.parseClaudeConfigPlan(ultraCfg)
        XCTAssertEqual(ultraParsed?.isFree, false)
        XCTAssertEqual(ultraParsed?.planName, "Ultra")
    }

    func testTelemetryParseCacheHitsAndInvalidatesOnFileChange() throws {
        UsageTelemetry.clearParseCacheForTesting()
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("leanlaw-cache-\(UUID().uuidString)", isDirectory: true)
        let codexDir = tmp.appendingPathComponent("codex", isDirectory: true)
        let claudeDir = tmp.appendingPathComponent("claude/proj", isDirectory: true)
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let tz = TimeZone(secondsFromGMT: 0)!
        let iso = ISO8601DateFormatter()
        let futureReset = now.addingTimeInterval(86400 * 3)
        let futureResetEpoch = Int(futureReset.timeIntervalSince1970)
        let futureResetISO = iso.string(from: futureReset)
        let planTS = now.addingTimeInterval(-600)
        let planTSISO = iso.string(from: planTS)
        let token1TSISO = iso.string(from: now.addingTimeInterval(-300))
        let token2TSISO = iso.string(from: now.addingTimeInterval(-120))

        let codexFile = codexDir.appendingPathComponent("session.jsonl")
        let codexLine1 = """
        {"timestamp":"\(planTSISO)","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.0,"window_minutes":10080,"resets_at":\(futureResetEpoch)},"plan_type":"pro"}}}
        """
        try (codexLine1 + "\n").write(to: codexFile, atomically: true, encoding: .utf8)

        let claudePlanFile = claudeDir.appendingPathComponent("plan.jsonl")
        let escapedPlan = "{\"plan\":{\"status\":\"ok\",\"plan\":\"Max\",\"windows\":[{\"label\":\"Weekly (all)\",\"percentUsed\":15.0,\"resetsAt\":\"\(futureResetISO)\"}]}}"
            .replacingOccurrences(of: "\"", with: "\\\"")
        let claudePlanLine1 = "{\"timestamp\":\"\(planTSISO)\",\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"content\":\"\(escapedPlan)\"}]}}"
        try (claudePlanLine1 + "\n").write(to: claudePlanFile, atomically: true, encoding: .utf8)

        let claudeTokensFile = claudeDir.appendingPathComponent("tokens.jsonl")
        let tokenLine1 = "{\"timestamp\":\"\(token1TSISO)\",\"message\":{\"usage\":{\"input_tokens\":1000000,\"output_tokens\":0,\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":0}}}"
        try (tokenLine1 + "\n").write(to: claudeTokensFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: planTS], ofItemAtPath: claudePlanFile.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: claudeTokensFile.path)

        let missingBridge = tmp.appendingPathComponent("missing-bridge.json")
        let missingClaudeCfg = tmp.appendingPathComponent("missing-claude.json")
        let codexCfg = ProviderConfig.defaultConfig(for: .codex)
        var claudeCfg = ProviderConfig.defaultConfig(for: .claude)
        claudeCfg.weeklyBudgetUnits = 100_000_000

        let c1 = UsageTelemetry.scanCodexSessions(sessionsDir: codexDir, providerConfig: codexCfg, timeZone: tz, now: now)
        let l1 = UsageTelemetry.scanClaudeUsage(projectsDir: claudeDir.deletingLastPathComponent(), providerConfig: claudeCfg, timeZone: tz, now: now, bridgeURL: missingBridge, claudeConfigURL: missingClaudeCfg)
        XCTAssertEqual(c1.burnPct, 42.0, accuracy: 0.01)
        XCTAssertEqual(l1.burnPct, 15.2, accuracy: 0.05)

        // Second scan on unchanged files should hit cache across Codex rate limits, Claude plan usage, and Claude token delta
        let c2 = UsageTelemetry.scanCodexSessions(sessionsDir: codexDir, providerConfig: codexCfg, timeZone: tz, now: now)
        let l2 = UsageTelemetry.scanClaudeUsage(projectsDir: claudeDir.deletingLastPathComponent(), providerConfig: claudeCfg, timeZone: tz, now: now, bridgeURL: missingBridge, claudeConfigURL: missingClaudeCfg)
        XCTAssertEqual(c2.burnPct, 42.0, accuracy: 0.01)
        XCTAssertEqual(l2.burnPct, 15.2, accuracy: 0.05)
        let hits = UsageTelemetry.parseCacheHitCountsForTesting()
        XCTAssertGreaterThanOrEqual(hits.codexHits, 1)
        XCTAssertGreaterThanOrEqual(hits.claudePlanHits, 1)
        XCTAssertGreaterThanOrEqual(hits.claudeTokenHits, 1)

        // Append newer entries (changing size & mtime) and verify cache invalidation reflects new values
        let codexLine2 = """
        {"timestamp":"\(token1TSISO)","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":55.5,"window_minutes":10080,"resets_at":\(futureResetEpoch)},"plan_type":"pro"}}}
        """
        try (codexLine1 + "\n" + codexLine2 + "\n").write(to: codexFile, atomically: true, encoding: .utf8)

        let tokenLine2 = "{\"timestamp\":\"\(token2TSISO)\",\"message\":{\"usage\":{\"input_tokens\":5000000,\"output_tokens\":0,\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":0}}}"
        try (tokenLine1 + "\n" + tokenLine2 + "\n").write(to: claudeTokensFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: claudeTokensFile.path)

        let c3 = UsageTelemetry.scanCodexSessions(sessionsDir: codexDir, providerConfig: codexCfg, timeZone: tz, now: now)
        let l3 = UsageTelemetry.scanClaudeUsage(projectsDir: claudeDir.deletingLastPathComponent(), providerConfig: claudeCfg, timeZone: tz, now: now, bridgeURL: missingBridge, claudeConfigURL: missingClaudeCfg)
        XCTAssertEqual(c3.burnPct, 55.5, accuracy: 0.01)
        XCTAssertEqual(l3.burnPct, 16.2, accuracy: 0.05)
    }

    func testCodexCreditsParsingCustomProfileAndFreePlanBurnTracking() throws {
        let now = UsageTelemetry.parseISO8601("2026-12-12T18:00:00Z")!
        let tz = TimeZone(secondsFromGMT: 0)!
        let futureReset = Int(now.timeIntervalSince1970) + 86400 * 7

        // 1. Parse string balance, numeric balance, and credit-only (primary == nil) record
        let jsonlString = """
        {"timestamp":"2026-12-12T17:41:01Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":100.0,"window_minutes":10080,"resets_at":\(futureReset)},"credits":{"has_credits":true,"unlimited":false,"balance":"46459.5266200000"},"spend_control_reached":false,"plan_type":"free"}}}
        """.data(using: .utf8)!
        let parsedStr = UsageTelemetry.parseCodexRateLimits(fromJSONLData: jsonlString)
        XCTAssertEqual(parsedStr?.creditsPresent, true)
        XCTAssertEqual(parsedStr?.hasCredits, true)
        XCTAssertEqual(parsedStr?.creditsUnlimited, false)
        XCTAssertEqual(parsedStr?.creditsBalance ?? -1, 46459.52662, accuracy: 0.001)
        XCTAssertEqual(parsedStr?.spendControlReached, false)

        let jsonlNumericNoPrimary = """
        {"timestamp":"2026-12-12T17:42:00Z","payload":{"type":"token_count","rate_limits":{"primary":null,"credits":{"has_credits":true,"unlimited":false,"balance":46459.53},"spend_control_reached":false,"plan_type":"free"}}}
        """.data(using: .utf8)!
        let parsedNum = UsageTelemetry.parseCodexRateLimits(fromJSONLData: jsonlNumericNoPrimary)
        XCTAssertEqual(parsedNum?.creditsPresent, true)
        XCTAssertEqual(parsedNum?.usedPercent ?? -1, 100.0, accuracy: 0.01)
        XCTAssertEqual(parsedNum?.creditsBalance ?? -1, 46459.53, accuracy: 0.01)

        // 2. Unsigned custom CODEX_HOME profile -> not runnable until signed in
        let unsignedHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlaw-codex-unsigned-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: unsignedHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: unsignedHome) }

        var creditCfg = ProviderConfig.defaultConfig(for: .codex) // useCreditsOverPlanLimits defaults true, zero expiry/budget
        creditCfg.profileHomeOverride = unsignedHome.path
        let unsignedSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertFalse(unsignedSnap.hasCredits)
        XCTAssertFalse(unsignedSnap.isCreditBurnTracking)
        XCTAssertTrue(unsignedSnap.detailLine.contains("not signed in yet"))

        // 3. Isolated custom CODEX_HOME profile directory (signed in on Free plan, no budget/expiry configured)
        let tmpHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("leanlaw-codex-home-\(UUID().uuidString)", isDirectory: true)
        let sessionsDir = tmpHome.appendingPathComponent("sessions/2026/12/12", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpHome) }

        let freeJWT = try makeDummyJWT(authClaims: ["chatgpt_plan_type": "free"])
        let authData = try JSONSerialization.data(withJSONObject: ["auth_mode": "chatgpt", "tokens": ["id_token": freeJWT]])
        try authData.write(to: tmpHome.appendingPathComponent("auth.json"))
        creditCfg.profileHomeOverride = tmpHome.path

        // 3a. Fresh signed-in custom profile before first session -> runnable bootstrap
        let freshSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertTrue(freshSnap.isFreePlan)
        XCTAssertTrue(freshSnap.hasCredits)
        XCTAssertTrue(freshSnap.isCreditBurnTracking)
        XCTAssertFalse(freshSnap.creditsExhausted)
        XCTAssertTrue(freshSnap.detailLine.contains("first run auto-detects credits"))

        // 3b. Free plan + auto-detected 46,459.53 credits -> runnable without manual budget/expiry
        let activeFile = sessionsDir.appendingPathComponent("rollout.jsonl")
        try jsonlNumericNoPrimary.write(to: activeFile)
        let activeSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertTrue(activeSnap.isFreePlan)
        XCTAssertTrue(activeSnap.isCreditBurnTracking)
        XCTAssertTrue(activeSnap.hasCredits)
        XCTAssertFalse(activeSnap.creditsExhausted)
        XCTAssertNil(activeSnap.fiveHourBurnPct)
        XCTAssertEqual(activeSnap.creditsBalance ?? -1, 46459.53, accuracy: 0.01)
        XCTAssertTrue(activeSnap.detailLine.contains("46,460 cr remaining"))

        // 3c. Paid account < 100% stays on normal plan tracking (surfacing credit count); at 100% switches to credits
        let paidUnderLine = """
        {"timestamp":"2026-12-12T17:45:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":58.0,"window_minutes":10080,"resets_at":\(futureReset)},"credits":{"has_credits":true,"unlimited":false,"balance":"46459.5266200000"},"spend_control_reached":false,"plan_type":"pro"}}}
        """.data(using: .utf8)!
        let paidJWT = try makeDummyJWT(authClaims: ["chatgpt_plan_type": "pro"])
        let paidAuth = try JSONSerialization.data(withJSONObject: ["auth_mode": "chatgpt", "tokens": ["id_token": paidJWT]])
        try paidAuth.write(to: tmpHome.appendingPathComponent("auth.json"))
        try paidUnderLine.write(to: activeFile)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: activeFile.path)
        let paidUnderSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertFalse(paidUnderSnap.isFreePlan)
        XCTAssertFalse(paidUnderSnap.isCreditBurnTracking)
        XCTAssertTrue(paidUnderSnap.hasCredits)
        XCTAssertEqual(paidUnderSnap.burnPct, 58.0, accuracy: 0.01)
        XCTAssertTrue(paidUnderSnap.detailLine.contains("46,460 cr"))

        let paidCappedLine = """
        {"timestamp":"2026-12-12T17:46:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":100.0,"window_minutes":10080,"resets_at":\(futureReset)},"credits":{"has_credits":true,"unlimited":false,"balance":"46459.5266200000"},"spend_control_reached":false,"plan_type":"pro"}}}
        """.data(using: .utf8)!
        try paidCappedLine.write(to: activeFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(10)], ofItemAtPath: activeFile.path)
        let paidOverSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertTrue(paidOverSnap.isCreditBurnTracking)
        XCTAssertTrue(paidOverSnap.hasCredits)
        XCTAssertTrue(paidOverSnap.detailLine.contains("46,460 cr remaining"))

        // 3d. Opt-out (useCreditsOverPlanLimits == false) blocks Free plan even with credits and shows Settings hint
        try authData.write(to: tmpHome.appendingPathComponent("auth.json"))
        try jsonlNumericNoPrimary.write(to: activeFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(20)], ofItemAtPath: activeFile.path)
        var optOutCfg = creditCfg
        optOutCfg.useCreditsOverPlanLimits = false
        let optOutSnap = UsageTelemetry.scanCodexSessions(providerConfig: optOutCfg, timeZone: tz, now: now)
        XCTAssertTrue(optOutSnap.isFreePlan)
        XCTAssertFalse(optOutSnap.isCreditBurnTracking)
        XCTAssertTrue(PaceEngine.isBlockedByFreePlan(providerConfig: optOutCfg, usage: optOutSnap))
        XCTAssertTrue(optOutSnap.detailLine.contains("enable Auto-use Credits"))

        // 3e. Bare Free plan with has_credits: false stays blocked even when useCreditsOverPlanLimits == true
        let bareFreeLine = """
        {"timestamp":"2026-12-12T17:48:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":7.0,"window_minutes":43200,"resets_at":\(futureReset)},"credits":{"has_credits":false,"unlimited":false,"balance":null},"spend_control_reached":false,"plan_type":"free"}}}
        """.data(using: .utf8)!
        try bareFreeLine.write(to: activeFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(30)], ofItemAtPath: activeFile.path)
        let bareFreeSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertTrue(bareFreeSnap.isFreePlan)
        XCTAssertFalse(bareFreeSnap.hasCredits)
        XCTAssertTrue(PaceEngine.isBlockedByFreePlan(providerConfig: creditCfg, usage: bareFreeSnap))

        // 3f. Depleted balance ("0.00" with has_credits: true) or spend_control_reached -> creditsExhausted = true, burnPct = 100
        let exhaustedLine = """
        {"timestamp":"2026-12-12T17:50:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":100.0,"window_minutes":10080,"resets_at":\(futureReset)},"credits":{"has_credits":true,"unlimited":false,"balance":"0.00"},"spend_control_reached":true,"plan_type":"free"}}}
        """.data(using: .utf8)!
        try exhaustedLine.write(to: activeFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(40)], ofItemAtPath: activeFile.path)
        let exSnap = UsageTelemetry.scanCodexSessions(providerConfig: creditCfg, timeZone: tz, now: now)
        XCTAssertTrue(exSnap.creditsExhausted)
        XCTAssertEqual(exSnap.burnPct, 100.0, accuracy: 0.01)
    }

    func testAutoDetectedResetScheduleAndRollForwardAcrossWindows() throws {
        // 1. Anchor 10 days in the past rolls forward by 2 weekly windows to the exact future weekday & hour
        let anchor = UsageTelemetry.parseISO8601("2026-12-06T04:06:44Z")! // Sun 04:06Z -> Sat 21:06 MST (UTC-7)
        let now = UsageTelemetry.parseISO8601("2026-12-16T10:00:00Z")! // 10 days later
        let rolled = UsageTelemetry.rollForwardReset(anchor, windowSeconds: PaceEngine.weekSeconds, now: now)
        XCTAssertEqual(rolled, UsageTelemetry.parseISO8601("2026-12-20T04:06:44Z")!)

        let edmonton = TimeZone(identifier: "America/Edmonton")!
        let schedule = UsageTelemetry.detectedResetSchedule(from: rolled, timeZone: edmonton)
        XCTAssertEqual(schedule?.weekday, .saturday)
        XCTAssertEqual(schedule?.hour, 21)

        // 2. Claude rolled-forward >7d expired boundary keeps detected reset schedule (both 0 post-reset tokens and >0 tokens)
        let tmpClaude = FileManager.default.temporaryDirectory.appendingPathComponent("claude-roll-\(UUID().uuidString)")
        let proj = tmpClaude.appendingPathComponent("proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpClaude) }

        let oldBridgeURL = tmpClaude.appendingPathComponent("missing-bridge.json")
        let innerPayload = #"{"plan":{"status":"ok","plan":"Max","windows":[{"label":"Weekly · all models","percentUsed":44,"resetsAt":"2026-12-06T04:06:44Z"}]}}"#
        let outerObj: [String: Any] = [
            "timestamp": "2026-12-05T12:00:00Z",
            "type": "user",
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "content": [["type": "text", "text": innerPayload]]]]
            ]
        ]
        var fileData = try JSONSerialization.data(withJSONObject: outerObj)
        fileData.append(Data("\n".utf8))
        let sessionURL = proj.appendingPathComponent("s1.jsonl")
        try fileData.write(to: sessionURL)

        var claudeCfg = ProviderConfig.defaultConfig(for: .claude)
        claudeCfg.weeklyBudgetUnits = 20_000_000

        let zeroSnap = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmpClaude,
            providerConfig: claudeCfg,
            timeZone: edmonton,
            now: now,
            bridgeURL: oldBridgeURL
        )
        XCTAssertEqual(zeroSnap.source, .liveServerQuota)
        XCTAssertEqual(zeroSnap.burnPct, 0.0, accuracy: 0.01)
        XCTAssertEqual(zeroSnap.resetsAt, UsageTelemetry.parseISO8601("2026-12-20T04:06:44Z")!)
        XCTAssertGreaterThan(zeroSnap.elapsedPct, 40.0)

        // Now add post-reset token activity (Dec 14, inside the current rolled window Dec 13..Dec 20)
        let postResetTokFile = proj.appendingPathComponent("tokens.jsonl")
        let tokLine = #"{"timestamp":"2026-12-14T12:00:00Z","message":{"usage":{"input_tokens":2000000,"output_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}"# + "\n"
        try tokLine.write(to: postResetTokFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: UsageTelemetry.parseISO8601("2026-12-14T12:00:00Z")!], ofItemAtPath: postResetTokFile.path)

        let postTokSnap = UsageTelemetry.scanClaudeUsage(
            projectsDir: tmpClaude,
            providerConfig: claudeCfg,
            timeZone: edmonton,
            now: now,
            bridgeURL: oldBridgeURL
        )
        XCTAssertEqual(postTokSnap.burnPct, 10.0, accuracy: 0.05)
        XCTAssertEqual(postTokSnap.resetsAt, UsageTelemetry.parseISO8601("2026-12-20T04:06:44Z")!)
        XCTAssertGreaterThan(postTokSnap.elapsedPct, 40.0)

        // 3. Codex expired >7d plan reset_at rolls forward into future window with non-zero elapsedPct
        let tmpCodex = FileManager.default.temporaryDirectory.appendingPathComponent("codex-roll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpCodex, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpCodex) }

        let oldEpoch = Int(anchor.timeIntervalSince1970)
        let codexJSONL = """
        {"timestamp":"2026-12-05T12:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":35.0,"window_minutes":10080,"resets_at":\(oldEpoch)},"plan_type":"pro"}}}
        """.data(using: .utf8)!
        try codexJSONL.write(to: tmpCodex.appendingPathComponent("r1.jsonl"))

        let codexSnap = UsageTelemetry.scanCodexSessions(
            sessionsDir: tmpCodex,
            providerConfig: ProviderConfig.defaultConfig(for: .codex),
            timeZone: edmonton,
            now: now
        )
        XCTAssertEqual(codexSnap.burnPct, 0.0, accuracy: 0.01)
        XCTAssertEqual(codexSnap.resetsAt, UsageTelemetry.parseISO8601("2026-12-20T04:06:44Z")!)
        XCTAssertGreaterThan(codexSnap.elapsedPct, 40.0)
    }

    func testCodexZeroBalanceWithHasCreditsFalseStopsEvenWithAllowFreePlan() throws {
        let now = UsageTelemetry.parseISO8601("2026-12-12T18:00:00Z")!
        let tz = TimeZone(secondsFromGMT: 0)!
        let futureReset = Int(now.timeIntervalSince1970) + 86400 * 7
        let tmpCodex = FileManager.default.temporaryDirectory.appendingPathComponent("codex-zero-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpCodex, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpCodex) }

        var cfg = ProviderConfig.defaultConfig(for: .codex)
        cfg.enabled = true
        cfg.allowFreePlan = true
        cfg.useCreditsOverPlanLimits = true

        // 1. Bare free account (has_credits: false, balance: null) -> not creditsExhausted, stays isFreePlan
        let bareLine = """
        {"timestamp":"2026-12-12T17:55:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":0.0,"window_minutes":43200,"resets_at":\(futureReset)},"credits":{"has_credits":false,"unlimited":false,"balance":null},"spend_control_reached":false,"plan_type":"free"}}}
        """.data(using: .utf8)!
        let file = tmpCodex.appendingPathComponent("rollout.jsonl")
        try bareLine.write(to: file)
        let bareSnap = UsageTelemetry.scanCodexSessions(sessionsDir: tmpCodex, providerConfig: cfg, timeZone: tz, now: now)
        XCTAssertTrue(bareSnap.isFreePlan)
        XCTAssertFalse(bareSnap.creditsExhausted)

        // 2. Explicit balance "0" even with has_credits: false -> creditsExhausted = true and PaceEngine blocks despite allowFreePlan = true
        let zeroLine = """
        {"timestamp":"2026-12-12T17:58:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":0.0,"window_minutes":43200,"resets_at":\(futureReset)},"credits":{"has_credits":false,"unlimited":false,"balance":"0"},"spend_control_reached":false,"plan_type":"free"}}}
        """.data(using: .utf8)!
        try zeroLine.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        let zeroSnap = UsageTelemetry.scanCodexSessions(sessionsDir: tmpCodex, providerConfig: cfg, timeZone: tz, now: now)
        XCTAssertTrue(zeroSnap.creditsExhausted)

        let policy = AutoDragPolicy.forPreset(.steadyPace)
        let decision = PaceEngine.evaluate(
            masterEnabled: true,
            providerConfig: cfg,
            usage: zeroSnap,
            now: now,
            policy: policy,
            timeZone: tz
        )
        XCTAssertFalse(decision.canRun)
        XCTAssertEqual(decision.reason, .creditsExhausted)
    }
}
