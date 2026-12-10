import Foundation
import LeanLawBarCore
import XCTest

final class PromptStoreTests: XCTestCase {
    func testDefaultsPreserveGuardrails() {
        let shared = PromptStore.defaultTemplate(for: .sharedRules)
        XCTAssertTrue(shared.contains("sorry"))
        XCTAssertTrue(shared.contains("Co-Authored-By"))
        XCTAssertTrue(shared.contains("join.txt"))
    }

    func testCustomSaveOverrideAndReset() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("prompts-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = PromptStore(promptsDirectory: tmp)

        XCTAssertFalse(store.isCustomized(.advisor))
        try store.saveCustomTemplate("Custom advisor prompt for {{block_id}}", for: .advisor)
        XCTAssertTrue(store.isCustomized(.advisor))
        XCTAssertEqual(store.template(for: .advisor), "Custom advisor prompt for {{block_id}}")

        try store.resetTemplate(for: .advisor)
        XCTAssertFalse(store.isCustomized(.advisor))
        XCTAssertEqual(store.template(for: .advisor), PromptStore.defaultTemplate(for: .advisor))
    }

    func testPromptBuilderRendersAllPlaceholders() {
        let cfg = AppConfig.default()
        let assignment = WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: "ita-corp-basics",
            blockTitle: "Corporate basics",
            reason: "Judge",
            branchName: "judge/ita-corp-basics-gemini"
        )
        let plan = ModelRouting.resolveExecutionPlan(for: .gemini, assignment: assignment, config: cfg)
        let rendered = PromptBuilder.buildPrompt(for: assignment, provider: .gemini, config: cfg, plan: plan)

        XCTAssertTrue(rendered.contains("ita-corp-basics"))
        XCTAssertTrue(rendered.contains("Google Gemini"))
        XCTAssertFalse(rendered.contains("{{block_id}}"))
        XCTAssertFalse(rendered.contains("{{shared_rules}}"))
        XCTAssertFalse(rendered.contains("{{advisor_guidance}}"))
        XCTAssertFalse(rendered.contains("{{model_family}}"))
        XCTAssertFalse(rendered.contains("{{steering_notes}}"))
    }

    func testSteeringNotesAndDraftPRRender() {
        var cfg = AppConfig.default()
        cfg.steeringProfile.steeringDirective = "Focus on corporate dividends and OBCA overlaps."
        cfg.steeringProfile.focusKeywords = ["dividends", "corporate"]
        cfg.steeringProfile.openDraftPRsOnly = true

        let assignment = WorkAssignment(
            kind: .claimAndEncode,
            blockID: "ita-dividends-integration",
            blockTitle: "Dividends and integration",
            reason: "Test",
            branchName: "rules/ita-dividends-integration"
        )
        let plan = ModelRouting.resolveExecutionPlan(for: .claude, assignment: assignment, config: cfg)
        let rendered = PromptBuilder.buildPrompt(for: assignment, provider: .claude, config: cfg, plan: plan)

        XCTAssertTrue(rendered.contains("Focus on corporate dividends and OBCA overlaps."))
        XCTAssertTrue(rendered.contains("dividends, corporate"))
        XCTAssertTrue(rendered.contains("gh pr create --draft"))
        XCTAssertFalse(rendered.contains("{{steering_notes}}"))
    }
}
