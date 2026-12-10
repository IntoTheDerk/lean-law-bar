import Foundation
import LeanLawBarCore
import XCTest

final class ModelRoutingTests: XCTestCase {
    func testParseAgyModelsOutputStripsSpinnerAndDetectsOrchestrators() {
        let raw = "\u{001B}[?25l\r⠋ Fetching available models...\r⠙ Fetching available models...\rgemini-4-neon-high             Gemini 4 Neon (High)\ngemini-pro-orchestrator-neon   Orchestrator (Neon)\ngemini-pro-orchestrator        Orchestrator (Carbon)\nclaude-sonnet-5-5-medium       Claude Sonnet 5.5 (Medium)\n"
        let parsed = ModelRouting.parseAgyModelsOutput(raw)
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(parsed[0].id, "gemini-4-neon-high")
        XCTAssertEqual(parsed[0].isOrchestrator, false)
        XCTAssertEqual(parsed[1].id, "gemini-pro-orchestrator-neon")
        XCTAssertEqual(parsed[1].displayName, "Orchestrator (Neon)")
        XCTAssertEqual(parsed[1].isOrchestrator, true)
    }

    func testEfficiencyPresetsConfigureModelsAndEffort() {
        var cfg = AppConfig.default()

        ModelRouting.applyPreset(.quotaSaver, to: &cfg)
        XCTAssertEqual(cfg.efficiencyPreset, .quotaSaver)
        XCTAssertEqual(cfg.providers[.gemini]?.modelOverride, "gemini-4-hydrogen-medium")
        XCTAssertEqual(cfg.providers[.claude]?.modelOverride, "haiku")
        XCTAssertEqual(cfg.providers[.claude]?.effort, .low)
        XCTAssertEqual(cfg.providers[.codex]?.modelOverride, "gpt-6-luna")
        XCTAssertEqual(cfg.providers[.codex]?.effort, .low)

        ModelRouting.applyPreset(.maxRigor, to: &cfg)
        XCTAssertEqual(cfg.providers[.gemini]?.modelOverride, "gemini-4-neon-xhigh")
        XCTAssertEqual(cfg.providers[.claude]?.modelOverride, "opus")
        XCTAssertEqual(cfg.providers[.claude]?.effort, .high)
        XCTAssertEqual(cfg.providers[.codex]?.effort, .xhigh)

        ModelRouting.applyPreset(.balanced, to: &cfg)
        XCTAssertEqual(cfg.providers[.gemini]?.strategy, .workerPlusAdvisor)
        XCTAssertEqual(cfg.providers[.gemini]?.modelOverride, "gemini-4-hydrogen-high")
        XCTAssertEqual(cfg.providers[.gemini]?.advisorModel, "gemini-4-neon-high")
        XCTAssertEqual(cfg.providers[.claude]?.strategy, .workerPlusAdvisor)
        XCTAssertEqual(cfg.providers[.claude]?.modelOverride, "haiku")
        XCTAssertEqual(cfg.providers[.claude]?.advisorModel, "sonnet")
        XCTAssertEqual(cfg.providers[.codex]?.strategy, .workerPlusAdvisor)
        XCTAssertEqual(cfg.providers[.codex]?.modelOverride, "gpt-6-luna")
        XCTAssertEqual(cfg.providers[.codex]?.advisorModel, "gpt-6.2-sol")
    }

    func testParseCodexModelsCacheFiltersVisibleEntries() {
        let json = """
        {
          "models": [
            {"slug": "gpt-6-luna", "display_name": "GPT-6-Luna", "visibility": "list"},
            {"slug": "gpt-6.2-sol", "display_name": "GPT-6.2-Sol", "visibility": "list"},
            {"slug": "gpt-reserve", "display_name": "GPT-Reserve", "visibility": "hide"}
          ]
        }
        """.data(using: .utf8)!
        let entries = ModelRouting.parseCodexModelsCache(json)
        XCTAssertEqual(entries.map(\.id), ["", "gpt-6-luna", "gpt-6.2-sol"])
    }

    func testRoleOverrideAndClaudeAgentsJSONAndCrossFamilyAdvisor() {
        var cfg = AppConfig.default()
        cfg.enableAdvisorSubagents = true
        cfg.crossFamilyAdvisorEnabled = true

        let judgeAssignment = WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: "ita-corp-basics",
            blockTitle: "Corporate basics",
            reason: "Judge",
            branchName: "judge/ita-corp-basics"
        )

        let claudePlan = ModelRouting.resolveExecutionPlan(
            for: .claude,
            assignment: judgeAssignment,
            config: cfg,
            underPaceProviders: [.claude, .gemini]
        )
        // Balanced preset sets judging override -> sonnet / high and haiku + sonnet advisor
        XCTAssertEqual(claudePlan.primaryModel, "sonnet")
        XCTAssertEqual(claudePlan.primaryEffort, .high)
        XCTAssertEqual(claudePlan.secondReaderProvider, .gemini)
        XCTAssertNotNil(claudePlan.claudeAgentsJSON)
        let agentsData = claudePlan.claudeAgentsJSON!.data(using: .utf8)!
        let agentsObj = try! JSONSerialization.jsonObject(with: agentsData) as! [String: [String: String]]
        XCTAssertEqual(agentsObj["legal-advisor"]?["model"], "sonnet")
        XCTAssertEqual(agentsObj["blind-second-reader"]?["model"], "sonnet")

        let encodePlan = ModelRouting.resolveExecutionPlan(
            for: .claude,
            assignment: nil,
            config: cfg
        )
        XCTAssertEqual(encodePlan.shortBadgeLabel, "Haiku · Sonnet advisor")

        let geminiPlan = ModelRouting.resolveExecutionPlan(for: .gemini, assignment: nil, config: cfg)
        XCTAssertEqual(geminiPlan.shortBadgeLabel, "Hydrogen · Neon advisor")

        let codexPlan = ModelRouting.resolveExecutionPlan(for: .codex, assignment: nil, config: cfg)
        XCTAssertEqual(codexPlan.shortBadgeLabel, "Luna · Sol advisor")
    }

    func testBackwardCompatibleV1ConfigDecoding() throws {
        let v1JSON = """
        {
          "masterEnabled": true,
          "runIntervalMinutes": 45,
          "maxConcurrentProviders": 2,
          "repoDirectory": "/tmp/repo",
          "selectedJurisdictions": ["federal"],
          "areasOfInterest": ["corporateBusinessTax"],
          "enabledWorkModes": ["crossFamilyJudging"],
          "timezoneIdentifier": "America/Edmonton",
          "syncClaudeBurnDir": true,
          "providers": {
            "claude": {
              "enabled": true,
              "runOnlyWhenUnderPace": true,
              "resetWeekday": "monday",
              "resetHour": 0,
              "weeklyBudgetUnits": 20000000,
              "reserveHeadroomPct": 15,
              "paceSlackPct": 0,
              "overrideState": { "none": {} },
              "modelOverride": "",
              "cliPathOverride": "",
              "permissionProfile": "auto"
            }
          }
        }
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(AppConfig.self, from: v1JSON).normalized()
        XCTAssertTrue(decoded.masterEnabled)
        XCTAssertEqual(decoded.efficiencyPreset, .balanced)
        XCTAssertTrue(decoded.enableAdvisorSubagents)
        XCTAssertNotNil(decoded.providers[.gemini])
        XCTAssertNotNil(decoded.providers[.codex])
    }
}
