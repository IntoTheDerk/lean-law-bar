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

    func testManagerLinkNoteRenderedByDefaultAndToggleable() {
        var cfg = AppConfig.default()
        let kinds: [AssignmentKind] = [.claimAndEncode, .activeClaim, .crossFamilyJudge, .flawFinding, .roadmapProposal]

        for kind in kinds {
            let assignment = WorkAssignment(
                kind: kind,
                blockID: "ita-corp-basics",
                blockTitle: "Corporate basics",
                reason: "Test",
                branchName: "rules/ita-corp-basics",
                claimIssueNumber: 63,
                prNumber: 12
            )
            let prompt = PromptBuilder.buildPrompt(for: assignment, provider: .claude, config: cfg)
            XCTAssertTrue(
                prompt.contains("These agents are managed with [LeanLawBar](https://github.com/IntoTheDerk/lean-law-bar)"),
                "Expected LeanLawBar manager link note for \(kind)"
            )
        }

        cfg.steeringProfile.includeManagerLinkInIssuesAndPRs = false
        let offPrompt = PromptBuilder.buildPrompt(
            for: WorkAssignment(
                kind: .claimAndEncode,
                blockID: "ita-corp-basics",
                blockTitle: "Corporate basics",
                reason: "Test",
                branchName: "rules/ita-corp-basics"
            ),
            provider: .claude,
            config: cfg
        )
        XCTAssertFalse(offPrompt.contains("These agents are managed with"))
    }

    func testAllPromptRolesRenderWithoutUnreplacedPlaceholders() {
        let cfg = AppConfig.default()
        let assignment = WorkAssignment(
            kind: .findingDetermination,
            blockID: "cc-46-2",
            blockTitle: "Treason communication fault element",
            reason: "Gate 3 review",
            branchName: "finding/cc-46-2-gemini",
            claimIssueNumber: 63,
            prNumber: 48,
            targetRepoSlug: "richardsondx/lean-canadian-law",
            briefURL: "https://law.nshipyard.com/report.txt",
            findingIssueNumber: 16,
            findingIssueURL: "https://github.com/richardsondx/lean-canadian-law/issues/16",
            statementHash: "stmt-6334193b"
        )
        let plan = ModelRouting.resolveExecutionPlan(for: .gemini, assignment: assignment, config: cfg)

        for role in PromptRole.allCases {
            let rendered = PromptBuilder.renderTemplate(
                role: role,
                assignment: assignment,
                provider: .gemini,
                config: cfg,
                plan: plan
            )
            XCTAssertFalse(rendered.contains("{{"), "Unreplaced placeholder in role \(role)")
            XCTAssertFalse(rendered.contains("}}"), "Unreplaced placeholder in role \(role)")
        }
    }

    func testUniversalProtocolTemplatesContainRequiredBars() {
        XCTAssertTrue(PromptStore.defaultTemplate(for: .crossFamilyJudge).contains("lawyer-agent.txt"))
        XCTAssertTrue(PromptStore.defaultTemplate(for: .claimAndEncode).contains("statement_hash"))
        XCTAssertTrue(PromptStore.defaultTemplate(for: .findingDetermination).contains("finding-protocol.md"))
        XCTAssertTrue(PromptStore.defaultTemplate(for: .provincialBuild).contains("LICENCE GATE"))
        XCTAssertTrue(PromptStore.defaultTemplate(for: .billLint).contains("lint_bill.py"))
        XCTAssertTrue(PromptStore.defaultTemplate(for: .showcaseSubmission).contains("showcase.txt"))
    }

    func testBuildPromptIncludesWrapUpAndConserveDirectives() {
        let cfg = AppConfig.default()
        let assignment = WorkAssignment(
            kind: .prFeedback,
            blockID: "eta-123-residential-complex",
            blockTitle: "Fix ETA-123",
            reason: "Maintain PR",
            branchName: "fix/eta-123"
        )

        let normalPrompt = PromptBuilder.buildPrompt(for: assignment, provider: .gemini, config: cfg, runwayMode: .normal)
        XCTAssertFalse(normalPrompt.contains("RUNWAY WRAP-UP MODE"))
        XCTAssertFalse(normalPrompt.contains("RUNWAY CONSERVE MODE"))

        let taperPrompt = PromptBuilder.buildPrompt(
            for: assignment,
            provider: .gemini,
            config: cfg,
            runwayMode: .taper,
            runwayReason: "14% weekly runway"
        )
        XCTAssertTrue(taperPrompt.contains("RUNWAY CONSERVE MODE (14% weekly runway)"))

        let wrapPrompt = PromptBuilder.buildPrompt(
            for: assignment,
            provider: .gemini,
            config: cfg,
            runwayMode: .wrapUp,
            runwayReason: "9% weekly runway"
        )
        XCTAssertTrue(wrapPrompt.contains("RUNWAY WRAP-UP MODE (ACTIVE (9% weekly runway))"))
        XCTAssertTrue(wrapPrompt.contains("Do NOT open new"))
    }

    func testLakeShimRuleAntiRubberStampAndAdvisorFallback() {
        let shared = PromptStore.defaultTemplate(for: .sharedRules)
        XCTAssertTrue(shared.contains("LEANLAWBAR_LAKE_SHIM"))
        XCTAssertTrue(shared.contains("NEVER prepend `$HOME/.elan/bin` ahead of `PATH`"))

        let judge = PromptStore.defaultTemplate(for: .crossFamilyJudge)
        XCTAssertTrue(judge.contains("NEVER write a Python/shell script that loops over rules"))

        var cfg = AppConfig.default()
        var codexCfg = ProviderConfig.defaultConfig(for: .codex)
        codexCfg.strategy = .workerPlusAdvisor
        codexCfg.modelOverride = "gpt-6-luna"
        codexCfg.advisorModel = "gpt-6.2-sol"
        cfg.providers[.codex] = codexCfg

        let assignment = WorkAssignment(
            kind: .crossFamilyJudge,
            blockID: "ita-administration",
            blockTitle: "Administration",
            reason: "Judge",
            branchName: "judge/ita-administration-codex"
        )
        let rendered = PromptBuilder.buildPrompt(for: assignment, provider: .codex, config: cfg)
        XCTAssertTrue(rendered.contains("instead of aborting"))
    }

    func testPRFeedbackPromptTargetsUpstreamMainIgnoresPublishAndForbidsWorkflowEdits() {
        let shared = PromptStore.defaultTemplate(for: .sharedRules)
        XCTAssertTrue(shared.contains(".github/workflows/"))

        let cfg = AppConfig.default()
        let assignment = WorkAssignment(
            kind: .prFeedback,
            blockID: "ita-125-5b-notwithstanding",
            blockTitle: "Fix ITA-125-5B",
            reason: "PR #491 needs attention (Conflicts) — address inside 48h window",
            branchName: "fix/finding-478-ita-125-5b-notwithstanding",
            prNumber: 491,
            existingHeadRef: "fix/finding-478-ita-125-5b-notwithstanding"
        )

        let rendered = PromptBuilder.buildPrompt(for: assignment, provider: .codex, config: cfg)
        XCTAssertTrue(rendered.contains("Trigger reason: PR #491 needs attention (Conflicts) — address inside 48h window"))
        XCTAssertTrue(rendered.contains("--json mergeable,mergeStateStatus"))
        XCTAssertTrue(rendered.contains("git fetch upstream main && git merge upstream/main"))
        XCTAssertTrue(rendered.contains("Ignore upstream maintenance checks `publish` (`Publish site data JSON`) and `readme-status`"))
        XCTAssertTrue(rendered.contains("NEVER edit `.github/workflows/`"))
        XCTAssertTrue(rendered.contains("do NOT edit files or post a duplicate no-op maintenance comment"))
    }

    func testFindingFixPromptWithoutDraftPRClarifiesReporterClaimWindowAndSkipsGate3() {
        let cfg = AppConfig.default()
        let assignment = WorkAssignment(
            kind: .findingFix,
            blockID: "oaspay-8-2",
            blockTitle: "Fix OASPAY-8-2: OASPAY-8-2 omits the French same-day age-65 trigger",
            reason: "Gate 4 confirmed finding — claim & prepare fix PR",
            branchName: "fix/oaspay-8-2-gh-949-codex",
            prNumber: nil,
            findingIssueNumber: 949,
            findingIssueURL: "https://github.com/richardsondx/lean-canadian-law/issues/949"
        )

        let rendered = PromptBuilder.buildPrompt(for: assignment, provider: .codex, config: cfg)
        XCTAssertTrue(rendered.contains("GATE 4 FIX IMPLEMENTATION (NO EXISTING DRAFT PR YET)"))
        XCTAssertTrue(rendered.contains("gh api user --jq .login"))
        XCTAssertTrue(rendered.contains("do NOT re-run Gate 3 determination"))
        XCTAssertTrue(rendered.contains("Closes #949"))
        XCTAssertTrue(rendered.contains("Closes #<claim_number>"))
        XCTAssertFalse(rendered.contains("EXISTING DRAFT PR PROMOTION"))
    }
}
