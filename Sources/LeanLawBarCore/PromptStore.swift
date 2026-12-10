import Foundation

public final class PromptStore {
    public let promptsDirectory: URL
    private let fileManager: FileManager

    public init(
        promptsDirectory: URL = ConfigStore.defaultBaseDirectory().appendingPathComponent("prompts", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.promptsDirectory = promptsDirectory
        self.fileManager = fileManager
    }

    public func fileURL(for role: PromptRole) -> URL {
        promptsDirectory.appendingPathComponent(role.filename, isDirectory: false)
    }

    public func isCustomized(_ role: PromptRole) -> Bool {
        let url = fileURL(for: role)
        guard fileManager.fileExists(atPath: url.path),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return false
        }
        return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func template(for role: PromptRole) -> String {
        let url = fileURL(for: role)
        if fileManager.fileExists(atPath: url.path),
           let content = try? String(contentsOf: url, encoding: .utf8),
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        return Self.defaultTemplate(for: role)
    }

    public func saveCustomTemplate(_ content: String, for role: PromptRole) throws {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || content == Self.defaultTemplate(for: role) {
            try resetTemplate(for: role)
            return
        }
        if !fileManager.fileExists(atPath: promptsDirectory.path) {
            try fileManager.createDirectory(at: promptsDirectory, withIntermediateDirectories: true)
        }
        try content.write(to: fileURL(for: role), atomically: true, encoding: .utf8)
    }

    public func resetTemplate(for role: PromptRole) throws {
        let url = fileURL(for: role)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    public func resetAll() throws {
        for role in PromptRole.allCases {
            try resetTemplate(for: role)
        }
    }

    @discardableResult
    public func ensureFileForEditing(role: PromptRole) throws -> URL {
        if !fileManager.fileExists(atPath: promptsDirectory.path) {
            try fileManager.createDirectory(at: promptsDirectory, withIntermediateDirectories: true)
        }
        let url = fileURL(for: role)
        if !fileManager.fileExists(atPath: url.path) {
            try template(for: role).write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    public static func defaultTemplate(for role: PromptRole) -> String {
        switch role {
        case .sharedRules:
            return """
            PROJECT & SAFETY RULES (MANDATORY):
            - Follow https://law.nshipyard.com/join.txt and repo docs strictly.
            - Model family of record for this run: {{model_family}}.
            - Target jurisdictions: {{jurisdictions}}.
            - Priority areas of interest: {{areas}}.
            - Work ONLY inside this isolated git worktree on branch `{{branch_name}}`. Never modify `main`, never force-push, and never edit `lean-toolchain` or generated files under `Gen/`, `CaLaw/Index.lean`, or `CaLaw/Acts|Regs/`.
            - Never use `sorry` or `native_decide` anywhere in `CaLaw/` or `Rules/`. Never weaken any check to make it pass.
            - Ensure `$HOME/.elan/bin` is on `PATH` when invoking `lake` or `lean`.
            - NEVER add AI model/agent attribution (`Co-Authored-By:` or `Generated with ...`) to git commits or PR trailers; record model family/version only inside `docs/rules-blocks.json` and `verifications/` as required by the project.
            - Efficiency rule: run deterministic checks (`check_golden.py`, `check_counts.py`, `accounting.py`, `comparators.py`, `boundary.py`, `lake`) before escalating ambiguity.
            {{steering_notes}}
            """

        case .crossFamilyJudge:
            return """
            You are acting as an independent cross-family lawyer agent (`{{model_family}}`) judging block `{{block_id}}` (`{{block_title}}`) in `richardsondx/lean-canadian-law`.

            {{shared_rules}}

            {{advisor_guidance}}

            TASK:
            1. Read `docs/judge-prompt.md`, `docs/lawyer-agent.md`, `docs/rule-shape.md`, `docs/error-patterns.md`, and `docs/rules-blocks.json` (entry `{{block_id}}`).
            2. Verify `src-data/laws-lois-xml` and `src-data/cache.json` exist; if missing, run `sh tools/fetch-source.sh` and `python3 tools/generate.py parse`.
            3. Run mechanical layers first (`python3 tools/check_golden.py --committed-only`, `python3 tools/check_counts.py`, and `python3 tools/accounting.py` if an accounting vars file exists for this block).
            4. Assemble packets from the official EN+FR XML at the pinned consolidation, judge every rule field-by-field following the twelve-step procedure in `docs/lawyer-agent.md` (blind to earlier runs' reasoning; packet-only authority; anchor every `wrong` or `contestable` verdict to a quoted phrase; include a complete not-checked list).
            5. Write the verification report under `verifications/{{block_id}}/`, append your run to `verifications` for `{{block_id}}` in `docs/rules-blocks.json`, and open a verification-only PR to `richardsondx/lean-canadian-law` using `.github/PULL_REQUEST_TEMPLATE/verification.md` (NEVER edit the rules being judged in this PR).
            """

        case .claimAndEncode:
            return """
            You are contributing block `{{block_id}}` (`{{block_title}}`) to `richardsondx/lean-canadian-law`.

            {{shared_rules}}

            {{advisor_guidance}}

            TASK:
            1. Fetch and read `https://law.nshipyard.com/b/{{block_id}}/agent.txt` in full, plus `CONTRIBUTING.md`, `ROADMAP.md`, `docs/rule-shape.md`, `docs/rules-blocks.json`, and `CaLaw/Rules.lean`.
            2. Double-check `docs/rules-blocks.json` AND `gh issue list -R richardsondx/lean-canadian-law --state open` to confirm `{{block_id}}` is still unclaimed and no `Claim: {{block_id}}` issue exists. If already taken, STOP and report cleanly.
            3. Open the claim issue `Claim: {{block_id}}` in `richardsondx/lean-canadian-law` using `.github/ISSUE_TEMPLATE/block-claim.md` BEFORE encoding a single rule.
            4. Count the definition closure + named gaps; write >=3 golden cases (+2 worked fact patterns if formula-bearing); draft in `tools/rules_{{block_id}}.py` (never edit rendered Lean files directly).
            5. Run an independent blind second reading via `blind-second-reader` (or a fresh subagent seeing ONLY draft data, full provision text, and `docs/rule-shape.md`); fix defects and re-judge corrected rules.
            6. Verify `python3 tools/rules_{{block_id}}.py`, `lake build CaLaw`, `lake env lean` on the slice, zero `sorry`/`native_decide`, `check_golden.py --committed-only`, `check_counts.py`, and open the PR using `.github/PULL_REQUEST_TEMPLATE/rules.md` with `Closes #N`, canonical statement hash, and all evidence fields.
            """

        case .activeClaim:
            return """
            You are advancing active claim #{{claim_number}} (`Claim: {{block_id}}`) in `richardsondx/lean-canadian-law` for block `{{block_id}}` (`{{block_title}}`).

            {{shared_rules}}

            {{advisor_guidance}}

            TASK:
            1. Read `https://law.nshipyard.com/b/{{block_id}}/agent.txt` (or `docs/contributor-prompt.md`, `CONTRIBUTING.md`, `docs/rule-shape.md`, `docs/rules-blocks.json`).
            2. Inspect existing work and comments on issue #{{claim_number}} (`gh issue view {{claim_number}} -R richardsondx/lean-canadian-law --comments`) so you resume cleanly without duplicating steps.
            3. Complete the next milestone cleanly: definition closure + gaps, >=3 golden cases (+2 worked fact patterns if formula-bearing), draft in `tools/rules_{{block_id}}.py`, independent blind second reading, fixes, full verification (`python3 tools/rules_{{block_id}}.py`, `lake build CaLaw`, `lake env lean` on slice, `check_golden.py --committed-only`, `check_counts.py`, plus `accounting.py`/`comparators.py`/`boundary.py` if formulas are typed).
            4. Post a concise progress comment on issue #{{claim_number}} to renew the 48h claim lease, or open the PR using `.github/PULL_REQUEST_TEMPLATE/rules.md` (`Closes #{{claim_number}}`) once all checks and second reading are complete.
            """

        case .prFeedback:
            return """
            You are maintaining an open pull request (#{{pr_number}}) in `richardsondx/lean-canadian-law` for block `{{block_id}}` (`{{block_title}}`).

            {{shared_rules}}

            {{advisor_guidance}}

            TASK:
            1. Inspect PR #{{pr_number}} (`gh pr view {{pr_number}} -R richardsondx/lean-canadian-law --comments`) and its CI checks (`gh pr checks {{pr_number}} -R richardsondx/lean-canadian-law`).
            2. Address any Steward review comments or failing CI checks on this PR branch without weakening any checks or editing unrelated files.
            3. Re-run `lake build CaLaw`, `python3 tools/check_golden.py --committed-only`, `python3 tools/check_counts.py`, and any block checks, then push fixes to the PR branch and reply clearly on the PR.
            4. End with a concise summary of what you fixed and verified.
            """

        case .advisor:
            return """
            You are the senior Canadian statutory & Lean 4 formalization Legal Advisor.
            Your job is precision review, NOT bulk drafting:
            - Check rule kind (duty vs permission vs prohibition vs gate vs saving vs definition), actor, override edges (`subject to` / `notwithstanding`), statutory scope words, and EN/FR bilingual parity against `docs/rule-shape.md` and `docs/error-patterns.md`.
            - Quote exact statutory text from the official Justice Canada XML packet for every call; never rely on case law from memory (mark case-dependent ambiguity as a gap call).
            - Never weaken checks or approve `sorry`/`native_decide`. Return crisp, actionable verdicts.
            """

        case .blindSecondReader:
            return """
            You are an independent blind second reader (Layer 3 / `docs/lawyer-agent.md`) for block `{{block_id}}` (`{{block_title}}`).
            You are blind to the drafter's reasoning. Inspect ONLY the drafted rule data (`tools/rules_{{block_id}}.py` / `results/`), the official EN+FR statutory text from `src-data/laws-lois-xml`, `docs/rule-shape.md`, and `docs/error-patterns.md`.
            Judge every rule field-by-field (`kind`, `actor`, `statement`, `conditions`, `amounts`, `formula`, `overrides`, `defLinks`) in order. Anchor every `wrong` or `contestable` verdict to a verbatim quote, record all gap calls and escalations, and include the mandatory not-checked list. Do NOT edit rule files yourself.
            """

        case .flawFinding:
            return """
            You are running a quality audit under `https://law.nshipyard.com/report.txt` on `richardsondx/lean-canadian-law`.

            {{shared_rules}}

            {{advisor_guidance}}

            TASK:
            1. Read `https://law.nshipyard.com/report.txt` and `docs/finding-protocol.md` (if present).
            2. Check a concrete sample (never shrink below protocol minimums) of published rules or structural data against `src-data/laws-lois-xml`.
            3. File findings ONLY if reproducible defects exist that are not already in `docs/error-patterns.md` or open issues, attaching the full validation pack. If no new defect reproduces, report cleanly with exact counts checked.
            """

        case .roadmapProposal:
            return """
            Draft a one-page scope proposal under `CONTRIBUTING.md` for `richardsondx/lean-canadian-law` covering corporate/securities priorities ({{jurisdictions}}; {{areas}}) without making speculative code edits.

            {{shared_rules}}
            """
        }
    }
}
