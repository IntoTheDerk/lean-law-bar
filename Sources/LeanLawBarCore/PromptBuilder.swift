import Foundation

public enum PromptBuilder {
    public static func buildPrompt(
        for assignment: WorkAssignment,
        provider: ProviderID,
        config: AppConfig,
        plan: ResolvedExecutionPlan? = nil,
        promptStore: PromptStore = PromptStore(),
        runwayMode: RunwayMode = .normal,
        runwayReason: String? = nil
    ) -> String {
        let resolved = plan ?? ModelRouting.resolveExecutionPlan(
            for: provider,
            assignment: assignment,
            config: config,
            promptStore: promptStore
        )
        let role = promptRole(for: assignment.kind)
        var rendered = renderTemplate(
            role: role,
            assignment: assignment,
            provider: provider,
            config: config,
            plan: resolved,
            promptStore: promptStore
        )
        if assignment.kind == .findingFix, let prNum = assignment.prNumber, prNum > 0 {
            let findingRef = assignment.findingIssueNumber.map { "#\($0)" } ?? "the linked finding"
            rendered += """


            EXISTING DRAFT PR PROMOTION (Gate 4):
            1. Finding \(findingRef) is now **Gate 3 Confirmed**, and Draft Fix PR #\(prNum) (`\(assignment.branchName)`) is already checked out in this worktree.
            2. Inspect Finding \(findingRef) (including the Gate 3 confirmation) and Draft PR #\(prNum) (`gh pr view \(prNum) -R \(assignment.targetRepoSlug) --comments && gh pr checks \(prNum) -R \(assignment.targetRepoSlug)`).
            3. Rebase cleanly onto `upstream/main` if needed, incorporate any valid notes from the Gate 3 determination, and check `docs/error-patterns.md` (add a concise non-duplicate entry if the confirmed pattern is not already covered).
            4. Run an isolated blind second reading on the fix diff against the official XML and verify all checks pass (`python3 tools/check_design_rules.py`, `python3 tools/check_counts.py`, `python3 tools/check_golden.py --committed-only`, block script, and `lake build` on touched Lean modules).
            5. Push any updates to `origin \(assignment.branchName)`, update PR #\(prNum)'s body (`gh pr edit \(prNum) -R \(assignment.targetRepoSlug)`) to remove "awaiting independent determination" and cite the Gate 3 confirmation, and **mark the PR ready for review with `gh pr ready \(prNum) -R \(assignment.targetRepoSlug)`**.
            6. Do NOT open a duplicate PR or a separate `Claim:` issue when Draft PR #\(prNum) already implements the fix cleanly.
            """
        } else if assignment.kind == .findingFix {
            let findingRef = assignment.findingIssueNumber.map { "#\($0)" } ?? "the linked finding"
            let issueTarget = assignment.findingIssueNumber.map(String.init) ?? "<finding_number>"
            rendered += """


            GATE 4 FIX IMPLEMENTATION (NO EXISTING DRAFT PR YET):
            1. Finding \(findingRef) is already **Gate 3 Confirmed** — do NOT re-run Gate 3 determination or abort because your model family matches the reporter's family (the reporter is permitted and prioritized to implement the Gate 4 fix).
            2. Inspect Finding \(findingRef) (`gh issue view \(issueTarget) -R \(assignment.targetRepoSlug) --json author,comments,state`) and compare your authenticated GitHub login (`gh api user --jq .login`) with `issue.author.login`:
               - If they match, YOU are the reporter and own the 7-day first-claim window — proceed with implementing the fix.
               - Only defer for the 7-day window if a DIFFERENT GitHub user authored Finding \(findingRef) and fewer than 7 days have passed since confirmation.
            3. Check open issues/PRs first to confirm no open fix PR or active `Claim:` already covers \(findingRef). If cleared, follow `docs/finding-protocol.md` Gate 4: open `Claim: <fix-id>` if required, add a concise non-duplicate entry in `docs/error-patterns.md` if the pattern is not already recorded, implement the fix + regenerate outputs, run an isolated blind second reading on the fix diff + all required checks (`python3 tools/check_design_rules.py`, `python3 tools/check_counts.py`, `python3 tools/check_golden.py --committed-only`, block script, and `lake build` on touched Lean modules), and open the fix PR cleanly with `Closes #\(issueTarget)` (and `Closes #<claim_number>` if you opened a `Claim:` issue, so GitHub closes both on merge; never mix fixes into a verdict PR).
            """
        } else if assignment.kind == .prFeedback,
                  let prNum = assignment.prNumber, prNum > 0,
                  assignment.reason.localizedCaseInsensitiveContains("close Draft PR") {
            rendered += """


            ORPHANED / REJECTED DRAFT PR CLEANUP (Finding Protocol Step 5):
            1. Inspect PR #\(prNum) (`gh pr view \(prNum) -R \(assignment.targetRepoSlug) --json number,title,body,state,isDraft,comments`) and its linked Finding issue(s).
            2. Confirm that the linked Finding issue(s) have closed without confirmation OR carry a terminal Gate 3 determination (`Already known`, `Out of scope`, or adjudicated `Not reproduced`), AND that PR #\(prNum) is still an unmerged Draft.
            3. If confirmed (and never otherwise), close Draft PR #\(prNum) cleanly citing the Finding outcome (`gh pr close \(prNum) -R \(assignment.targetRepoSlug) --comment "Closing pre-prepared Draft fix PR per Finding Protocol Step 5: linked Finding #<n> closed/resolved without confirmation." --delete-branch`).
            4. If the finding is actually active/confirmed or another contributor's work depends on it, leave it open and report clearly.
            """
        }
        switch runwayMode {
        case .wrapUp:
            let reasonSuffix = runwayReason.map { " (\($0))" } ?? ""
            rendered += """


            RUNWAY WRAP-UP MODE (ACTIVE\(reasonSuffix)):
            Quota or schedule runway is nearly exhausted. Close out this item cleanly and quickly so nothing is left hanging for the project:
            - Keep scope strictly minimal: resolve only blocking checks/conflicts/feedback, promote the ready Draft PR (`gh pr ready`), close the orphaned draft, or push a clean checkpoint/progress update on the active claim.
            - Execute checks directly with the runner model; do NOT spawn extra advisor subagents unless an isolated blind second reading is strictly required for PR promotion/submission.
            - Do NOT open new `Claim:` issues, new finding issues, or follow-up PRs.
            - If an active claim cannot finish cleanly within ~15–20 minutes, push verified progress or post a clear handoff/status comment (or release the claim cleanly if blocked) well before timeout so the 48h lease is never left dangling.
            """
        case .taper:
            let reasonSuffix = runwayReason.map { " (\($0))" } ?? ""
            rendered += """


            RUNWAY CONSERVE MODE\(reasonSuffix):
            Remaining quota/schedule runway is moderate. Complete this task in one focused pass; avoid unnecessary subagent escalations, tangents, or opening new claims/audits.
            """
        case .normal:
            break
        }
        return rendered
    }

    public static func buildSecondReaderPrompt(
        for assignment: WorkAssignment,
        secondReaderProvider: ProviderID,
        config: AppConfig,
        promptStore: PromptStore = PromptStore()
    ) -> String {
        let resolved = ModelRouting.resolveExecutionPlan(
            for: secondReaderProvider,
            assignment: assignment,
            config: config,
            promptStore: promptStore
        )
        return renderTemplate(
            role: .blindSecondReader,
            assignment: assignment,
            provider: secondReaderProvider,
            config: config,
            plan: resolved,
            promptStore: promptStore
        )
    }

    public static func renderTemplate(
        role: PromptRole,
        assignment: WorkAssignment,
        provider: ProviderID,
        config: AppConfig,
        plan: ResolvedExecutionPlan,
        promptStore: PromptStore = PromptStore()
    ) -> String {
        let areasText = config.areasOfInterest.map(\.displayName).joined(separator: ", ")
        let jurisdictionsText = config.selectedJurisdictions.map(\.displayName).joined(separator: ", ")

        let sharedRaw = promptStore.template(for: .sharedRules)
        let steeringNotes = buildSteeringNotes(config: config)
        let sharedRendered = substitute(
            sharedRaw,
            assignment: assignment,
            provider: provider,
            areasText: areasText.isEmpty ? "All" : areasText,
            jurisdictionsText: jurisdictionsText,
            sharedRules: "",
            advisorGuidance: "",
            steeringNotes: steeringNotes
        )

        let advisorGuidance = buildAdvisorGuidance(provider: provider, config: config, plan: plan)
        let mainRaw = promptStore.template(for: role)

        return substitute(
            mainRaw,
            assignment: assignment,
            provider: provider,
            areasText: areasText.isEmpty ? "All" : areasText,
            jurisdictionsText: jurisdictionsText,
            sharedRules: sharedRendered,
            advisorGuidance: advisorGuidance,
            steeringNotes: steeringNotes
        )
    }

    public static func promptRole(for kind: AssignmentKind) -> PromptRole {
        switch kind {
        case .prFeedback: return .prFeedback
        case .activeClaim: return .activeClaim
        case .crossFamilyJudge: return .crossFamilyJudge
        case .claimAndEncode: return .claimAndEncode
        case .findingDetermination, .findingFix: return .findingDetermination
        case .adversarialBilingual: return .adversarialBilingual
        case .flawFinding: return .flawFinding
        case .provincialBuild: return .provincialBuild
        case .billLint: return .billLint
        case .roadmapProposal: return .roadmapProposal
        }
    }

    private static func buildAdvisorGuidance(
        provider: ProviderID,
        config: AppConfig,
        plan: ResolvedExecutionPlan
    ) -> String {
        switch plan.strategy {
        case .direct:
            return "EXECUTION STRATEGY (Direct): Work methodically in this single session, running mechanical tools before LLM reasoning."
        case .orchestrator:
            return """
            EXECUTION STRATEGY (Orchestrator):
            - Act as coordinator: run cheap deterministic checks (`tools/fetch-source.sh`, `tools/generate.py`, `tools/accounting.py`, `tools/check_golden.py`, `lake`) directly first.
            - Delegate bulk reading or isolated second-reading verification to fresh subagents with bounded scope and only escalate true statutory ambiguities.
            """
        case .workerPlusAdvisor:
            let workerLabel = plan.primaryModel.isEmpty ? "the configured runner model" : "`\(plan.primaryModel)`"
            let advisorLabel = plan.advisorModel.isEmpty ? "the configured advisor model" : "`\(plan.advisorModel)`"
            if provider == .claude && config.enableAdvisorSubagents {
                return """
                EXECUTION STRATEGY (Runner + Advisors):
                - You are the \(workerLabel) runner executing routine file/XML lookups, Python checks, and `lake` commands yourself.
                - Use the preconfigured `legal-advisor` subagent (\(advisorLabel)) sparingly for hard statutory interpretation calls, rule-kind boundaries, and final sanity checks.
                - Use the preconfigured `blind-second-reader` subagent (\(advisorLabel)) for independent blind Layer 3 second readings (pass ONLY draft rule data, full provision text, and `docs/rule-shape.md` — never your drafting reasoning).
                """
            }
            if provider == .gemini {
                return """
                EXECUTION STRATEGY (Runner + Neon Orchestrator / Advisor):
                - Execute routine XML lookups, Python checks, and `lake` builds directly with the \(workerLabel) runner first.
                - Escalate hard statutory calls, borderline rule kinds, orchestration, or independent second readings to an isolated subagent using \(advisorLabel) (seeing only draft data, statutory text, and `docs/rule-shape.md`).
                - If \(advisorLabel) is unavailable in this environment/account, run the escalation or independent second reading in an isolated fresh subagent on your current runner model instead of aborting.
                """
            }
            return """
            EXECUTION STRATEGY (Runner + Advisor):
            - Execute routine XML lookups, Python checks, and `lake` builds directly with the \(workerLabel) runner first.
            - Escalate hard statutory calls, borderline rule kinds, or independent second readings to an isolated subagent using \(advisorLabel) (seeing only draft data, statutory text, and `docs/rule-shape.md`).
            - If \(advisorLabel) is unavailable in this environment/account, run the escalation or independent second reading in an isolated fresh subagent on your current runner model instead of aborting.
            """
        }
    }

    private static func buildSteeringNotes(config: AppConfig) -> String {
        let s = config.steeringProfile
        var lines: [String] = []
        let dir = s.steeringDirective.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            lines.append("- Steering directive: \(dir)")
        }
        let kws = s.focusKeywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !kws.isEmpty {
            lines.append("- Focus keywords: \(kws.joined(separator: ", "))")
        }
        if !s.preferredActs.isEmpty {
            lines.append("- Preferred Acts: \(s.preferredActs.joined(separator: ", "))")
        }
        if s.openDraftPRsOnly {
            lines.append("- Pull requests MUST be opened as drafts (`gh pr create --draft`).")
        }
        if s.includeManagerLinkInIssuesAndPRs {
            let trimmedURL = s.managerRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = trimmedURL.isEmpty ? SteeringProfile.defaultManagerRepoURL : trimmedURL
            lines.append("- Whenever opening any GitHub issue (claim, finding, or proposal) or pull request, include this note in the issue/PR body (never as a git commit trailer): \"These agents are managed with [LeanLawBar](\(url)), which helps organize what you want to work on and run spare compute efficiently.\"")
        }
        return lines.joined(separator: "\n")
    }

    private static func substitute(
        _ text: String,
        assignment: WorkAssignment,
        provider: ProviderID,
        areasText: String,
        jurisdictionsText: String,
        sharedRules: String,
        advisorGuidance: String,
        steeringNotes: String
    ) -> String {
        let brief = assignment.briefURL ?? "https://law.nshipyard.com/b/\(assignment.blockID)/agent.txt"
        let stmtHash = assignment.statementHash ?? "verify in docs/rules-blocks.json"
        let findingNum = assignment.findingIssueNumber.map { "#\($0)" } ?? "see findings board"
        let findingURL = assignment.findingIssueURL ?? "https://law.nshipyard.com/findings"
        let targetJurisdiction = assignment.blockID
            .replacingOccurrences(of: "lean-", with: "")
            .replacingOccurrences(of: "-law", with: "")

        return text
            .replacingOccurrences(of: "{{block_id}}", with: assignment.blockID)
            .replacingOccurrences(of: "{{block_title}}", with: assignment.blockTitle)
            .replacingOccurrences(of: "{{model_family}}", with: provider.modelFamily)
            .replacingOccurrences(of: "{{branch_name}}", with: assignment.branchName)
            .replacingOccurrences(of: "{{claim_number}}", with: String(assignment.claimIssueNumber ?? 0))
            .replacingOccurrences(of: "{{pr_number}}", with: String(assignment.prNumber ?? 0))
            .replacingOccurrences(of: "{{assignment_reason}}", with: assignment.reason)
            .replacingOccurrences(of: "{{target_repo}}", with: assignment.targetRepoSlug)
            .replacingOccurrences(of: "{{brief_url}}", with: brief)
            .replacingOccurrences(of: "{{statement_hash}}", with: stmtHash)
            .replacingOccurrences(of: "{{finding_issue}}", with: findingNum)
            .replacingOccurrences(of: "{{finding_url}}", with: findingURL)
            .replacingOccurrences(of: "{{target_jurisdiction}}", with: targetJurisdiction)
            .replacingOccurrences(of: "{{areas}}", with: areasText)
            .replacingOccurrences(of: "{{jurisdictions}}", with: jurisdictionsText)
            .replacingOccurrences(of: "{{shared_rules}}", with: sharedRules)
            .replacingOccurrences(of: "{{advisor_guidance}}", with: advisorGuidance)
            .replacingOccurrences(of: "{{steering_notes}}", with: steeringNotes)
    }
}
