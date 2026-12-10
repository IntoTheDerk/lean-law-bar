import Foundation

public enum PromptBuilder {
    public static func buildPrompt(
        for assignment: WorkAssignment,
        provider: ProviderID,
        config: AppConfig
    ) -> String {
        let areasText = config.areasOfInterest.map(\.displayName).joined(separator: ", ")
        let jurisdictionsText = config.selectedJurisdictions.map(\.displayName).joined(separator: ", ")

        let commonRules = """
        PROJECT & SAFETY RULES (MANDATORY):
        - Follow https://law.nshipyard.com/join.txt and repo docs strictly.
        - Model family of record for this run: \(provider.modelFamily).
        - Target jurisdictions: \(jurisdictionsText).
        - Priority areas of interest: \(areasText.isEmpty ? "All" : areasText).
        - Work ONLY inside this isolated git worktree on branch `\(assignment.branchName)`. Never modify `main`, never force-push, and never edit `lean-toolchain` or generated files under `Gen/`, `CaLaw/Index.lean`, or `CaLaw/Acts|Regs/`.
        - Never use `sorry` or `native_decide` anywhere in `CaLaw/` or `Rules/`. Never weaken any check to make it pass.
        - Ensure `$HOME/.elan/bin` is on `PATH` when invoking `lake` or `lean`.
        - NEVER add AI attribution (`Co-Authored-By:` or `Generated with ...`) to git commits or PR trailers; record model family/version only inside `docs/rules-blocks.json` and `verifications/` as required by the project.
        - Before pushing or opening any PR, run all required checks and confirm they pass cleanly.
        """

        switch assignment.kind {
        case .prFeedback:
            return """
            You are maintaining an open pull request (#\(assignment.prNumber ?? 0)) in `richardsondx/lean-canadian-law` for block `\(assignment.blockID)` (`\(assignment.blockTitle)`).

            \(commonRules)

            TASK:
            1. Inspect PR #\(assignment.prNumber ?? 0) (`gh pr view \(assignment.prNumber ?? 0) -R richardsondx/lean-canadian-law --comments`) and its CI checks (`gh pr checks \(assignment.prNumber ?? 0) -R richardsondx/lean-canadian-law`).
            2. Address any Steward review comments or failing CI checks on this PR branch without weakening any checks or editing unrelated files.
            3. Re-run `lake build CaLaw`, `python3 tools/check_golden.py --committed-only`, `python3 tools/check_counts.py`, and any block checks, then push fixes to the PR branch and reply clearly on the PR.
            4. End with a concise summary of what you fixed and verified.
            """

        case .activeClaim:
            return """
            You are advancing active claim #\(assignment.claimIssueNumber ?? 0) (`Claim: \(assignment.blockID)`) in `richardsondx/lean-canadian-law` for block `\(assignment.blockID)` (`\(assignment.blockTitle)`).

            \(commonRules)

            TASK:
            1. Read `https://law.nshipyard.com/b/\(assignment.blockID)/agent.txt` (or `docs/contributor-prompt.md`, `CONTRIBUTING.md`, `docs/rule-shape.md`, `docs/rules-blocks.json`).
            2. Inspect existing work and comments on issue #\(assignment.claimIssueNumber ?? 0) (`gh issue view \(assignment.claimIssueNumber ?? 0) -R richardsondx/lean-canadian-law --comments`) so you resume cleanly without duplicating steps.
            3. Complete the next milestone cleanly: definition closure + gaps, >=3 golden cases (+2 worked fact patterns if formula-bearing), draft in `tools/rules_\(assignment.blockID).py`, independent blind second reading in a separate subagent/session, fixes, full verification (`python3 tools/rules_\(assignment.blockID).py`, `lake build CaLaw`, `lake env lean` on slice, `check_golden.py --committed-only`, `check_counts.py`, plus `accounting.py`/`comparators.py`/`boundary.py` if formulas are typed).
            4. Post a concise progress comment on issue #\(assignment.claimIssueNumber ?? 0) to renew the 48h claim lease, or open the PR using `.github/PULL_REQUEST_TEMPLATE/rules.md` (`Closes #\(assignment.claimIssueNumber ?? 0)`) once all checks and second reading are complete.
            """

        case .crossFamilyJudge:
            return """
            You are acting as an independent cross-family lawyer agent (`\(provider.modelFamily)`) judging block `\(assignment.blockID)` (`\(assignment.blockTitle)`) in `richardsondx/lean-canadian-law`.

            \(commonRules)

            TASK:
            1. Read `docs/judge-prompt.md`, `docs/lawyer-agent.md`, `docs/rule-shape.md`, `docs/error-patterns.md`, and `docs/rules-blocks.json` (entry `\(assignment.blockID)`).
            2. Verify `src-data/laws-lois-xml` and `src-data/cache.json` exist; if missing, run `sh tools/fetch-source.sh` and `python3 tools/generate.py parse`.
            3. Run mechanical layers (`python3 tools/check_golden.py --committed-only`, `python3 tools/check_counts.py`, and `python3 tools/accounting.py` if an accounting vars file exists for this block).
            4. Assemble full packets from the official EN+FR XML at the pinned consolidation, judge every rule field-by-field following the twelve-step procedure in `docs/lawyer-agent.md` (blind to earlier runs' reasoning; packet-only authority; anchor every `wrong` or `contestable` verdict to a quoted phrase; include a complete not-checked list).
            5. Write the verification report under `verifications/\(assignment.blockID)/`, append your run to `verifications` for `\(assignment.blockID)` in `docs/rules-blocks.json`, and open a verification-only PR to `richardsondx/lean-canadian-law` using `.github/PULL_REQUEST_TEMPLATE/verification.md` (NEVER edit the rules being judged in this PR).
            """

        case .claimAndEncode:
            return """
            You are contributing block `\(assignment.blockID)` (`\(assignment.blockTitle)`) to `richardsondx/lean-canadian-law`.

            \(commonRules)

            TASK:
            1. Fetch and read `https://law.nshipyard.com/b/\(assignment.blockID)/agent.txt` in full, plus `CONTRIBUTING.md`, `ROADMAP.md`, `docs/rule-shape.md`, `docs/rules-blocks.json`, and `CaLaw/Rules.lean`.
            2. Double-check `docs/rules-blocks.json` AND `gh issue list -R richardsondx/lean-canadian-law --state open` to confirm `\(assignment.blockID)` is still unclaimed and no `Claim: \(assignment.blockID)` issue exists. If already taken, STOP and report cleanly.
            3. Open the claim issue `Claim: \(assignment.blockID)` in `richardsondx/lean-canadian-law` using `.github/ISSUE_TEMPLATE/block-claim.md` BEFORE encoding a single rule.
            4. Count the definition closure + named gaps; write >=3 golden cases (+2 worked fact patterns if formula-bearing); draft in `tools/rules_\(assignment.blockID).py` (never edit rendered Lean files directly).
            5. Run an independent blind second reading in a separate subagent/fresh run seeing only draft data, full provision text, and `docs/rule-shape.md`; fix defects and re-judge fixed rules.
            6. Verify `python3 tools/rules_\(assignment.blockID).py`, `lake build CaLaw`, `lake env lean` on the slice, zero `sorry`/`native_decide`, `check_golden.py --committed-only`, `check_counts.py`, and open the PR using `.github/PULL_REQUEST_TEMPLATE/rules.md` with `Closes #N`, canonical statement hash, and all evidence fields.
            """

        case .flawFinding:
            return """
            You are running a quality audit under `https://law.nshipyard.com/report.txt` on `richardsondx/lean-canadian-law`.

            \(commonRules)

            TASK:
            1. Read `https://law.nshipyard.com/report.txt` and `docs/finding-protocol.md` (if present).
            2. Check a concrete sample (never shrink below protocol minimums) of published rules or structural data against `src-data/laws-lois-xml`.
            3. File findings ONLY if reproducible defects exist that are not already in `docs/error-patterns.md` or open issues, attaching the full validation pack. If no new defect reproduces, report cleanly with exact counts checked.
            """

        case .roadmapProposal:
            return """
            Draft a one-page scope proposal under `CONTRIBUTING.md` for `richardsondx/lean-canadian-law` covering corporate/securities priorities (\(jurisdictionsText); \(areasText)) without making speculative code edits.
            """
        }
    }
}
