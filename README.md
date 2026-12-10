# LeanLawBar

A lightweight, native macOS menu bar control plane for contributing spare AI compute across **Claude Code**, **Gemini (Antigravity CLI `agy`)**, and **Codex** to [`richardsondx/lean-canadian-law`](https://github.com/richardsondx/lean-canadian-law) and the provincial Lean Canadian Law repositories.

LeanLawBar keeps a single toggle in your macOS menu bar so you can pause or resume participation anytime, compare live **burn vs. weekly pace** for each provider, guard your remaining quota, and direct work toward the jurisdictions, legal domains, and contribution modes you care about.

---

## Features

- **Unified Control for Claude, Gemini (`agy`), and Codex**
  - Detects local installations, authentication status, GitHub CLI (`gh`), Lean 4 (`elan` / `lake`), and your local `lean-canadian-law` fork/clone in one **Setup** tab.
  - Offers one-click setup actions: install `agy`, open Terminal sign-in flows, or fork/clone, fetch Justice Canada XML, parse `src-data/cache.json`, and run `lake build CaLaw`.
  - Runs each provider headlessly inside an isolated git worktree (`~/Library/Application Support/LeanLawBar/worktrees/...`) so `main` stays clean and providers never collide.

- **Burn vs. Weekly Pace Guard (`Run only when under pace`)**
  - **Gemini (`agy`)**: Reads live quota and reset windows directly from `agy usage --json` (with metadata-only local transcript size fallback when offline or API-key billed).
  - **Codex**: Reads the latest server `rate_limits` (`used_percent`, `window_minutes`, `resets_at`) emitted in `~/.codex/sessions/`.
  - **Claude**: Computes weighted weekly token burn from `~/.claude/projects/*/*.jsonl`, supports 1-click percentage calibration (`baseline + delta`), and accepts live quota sync via `claude-usage-bridge.json`.
- **Single-Hub Control & Conflict Guard**
  - Detects and parks standalone runners targeting `lean-canadian-law` so multiple agents never collide on claims or worktrees: `~/.claude/burn/state.json`, standalone `~/.claude/skills/burn/SKILL.md`, active `lean-canadian-law` Antigravity sidecars, Codex automations, and competing LaunchAgents.
  - One-click **Take Over as Hub** (also automatic on **Start** when enabled) parks `~/.claude/burn/state.json`, converts `/burn` into a passive usage bridge back to `LeanLawBar`, disables competing `lean-canadian-law` Gemini sidecars while leaving unrelated tasks untouched, and adopts in-progress drafts/branches safely.
- **Native Gavel Menu Bar Icon & System Startup**
  - Custom template vector gavel + sounding block icon in the macOS menu bar (with distinct paused, armed, active strike, and conflict indicators) plus a matching `AppIcon.icns`.
  - Runs automatically on login via `~/Library/LaunchAgents/com.intothederk.leanlawbar.plist` (`RunAtLoad = true`).
  - Each provider shows a visual burn bar against the current **Week Elapsed %** marker and a configurable reserve cap (default `85%`, preserving `15%` headroom for interactive work).
  - Per-provider toggles let you enforce **Run only under pace**, grant timed (`2h`, `6h`, `24h`) or permanent overrides, or trigger **Run Now** manually.

- **Work Scope, Areas of Interest & Jurisdictions**
  - **Jurisdictions**: Target Federal (`lean-canadian-law`) and track status across Ontario, Alberta, British Columbia, and remaining provinces/territories (noting LegisQuebec's statutory restriction).
  - **Areas of Interest**: Prioritize Corporate & Business Tax, Securities & Capital Markets, GST/HST & Excise, Bankruptcy & Insolvency, Personal Tax & Benefits, EI, CPP/OAS, Student Loans, or Criminal Code.
  - **Cross-Family Judging & Claim Protection**:
    - Automatically enforces the project's **48-hour claim lease** and **48-hour PR feedback** rules first so active claims and open PRs never lapse.
    - Routes **cross-family judging** (`done` blocks) only to model families that have not yet verified that block (`Anthropic Claude`, `Google Gemini`, `OpenAI Codex`), with no claim lease required.
    - Never holds more than one active `Claim: <block-id>` per contributor at a time when encoding unclaimed blocks.

- **Passive End-to-End Autopilot & Auto-Drag Presets**
  - Switch between **Steady Pace**, **End-of-Week Sweep** (soaks up expiring weekly quota in the final 24h), **Night Owl** (`22:00–08:00` & weekends), **Continuous Drain**, or **Custom** rules.
  - Built-in passive safety guards: configurable 5-hour burst ceiling, per-run watchdog timeout, failure backoff cooldown, optional AC-power requirement, parallel multi-provider dispatch, and hourly `upstream/main` sync + stale worktree cleanup.

- **Steering & Settings of Interest (`Work` tab)**
  - Set **Work Bias** (`Balanced`, `Judging First`, `Encoding First`, `Maintenance Only`), **Preferred Acts**, comma-separated **Focus Keywords**, block exclusions, draft-PR / auto-claim toggles, and a custom **Steering Directive** injected into every run.

- **In-Progress & Completed Activity Tracking (`Activity` tab)**
  - Unified scorecard showing active runs (with live timers and log tails), open claims (`48h` lease countdown), open PRs (review & CI status), dirty/ahead local worktrees, merged PRs, closed claims, registry-credited `done` blocks, and local run logs.

- **Model Preferences, Orchestrators & Advisors (`Models` tab)**
  - Choose one-click **Efficiency Presets** (**Balanced**, **Quota Saver**, **Max Rigor**, or **Custom**).
  - Select live models from `agy models` (including `gemini-pro-orchestrator-neon` / `argon`), Claude aliases/models (`sonnet`, `opus`, `haiku`), and Codex models + reasoning effort (`low`–`max`).
  - Configure **Direct**, **Orchestrator**, or **Worker + Advisor** strategies, per-role overrides (`Drafting`, `Judging`, `PR Maintenance`), Claude `--agents` (`legal-advisor` & `blind-second-reader`), and optional cross-family Stage-2 blind second-reader runs.

- **Editable Prompt Library (`Prompts` tab)**
  - Inspect, customize, preview rendered templates, or reset built-in prompts (`Shared Rules`, `Cross-Family Judge`, `Claim & Encode`, `Active Claim`, `PR Follow-up`, `Legal Advisor`, `Blind Second Reader`, `Flaw Audit`, `Proposal`), stored as plain `.md` files under `~/Library/Application Support/LeanLawBar/prompts/`.

- **Native & Zero-Dependency**
  - Pure Swift + AppKit + SwiftUI (`LSUIElement` menu bar app, macOS 13.0+).
  - Starts **paused** (`masterEnabled = false`) on first install so zero tokens are spent until you turn it on.

---

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode Command Line Tools / Swift 5.10+
- GitHub CLI (`gh`), `git`, `python3`, and `elan` / Lean `4.23.0` (one-click repo setup included in the app)
- One or more supported agent CLIs: `claude`, `agy`, `codex`

---

## Install

```bash
git clone https://github.com/IntoTheDerk/lean-law-bar.git
cd lean-law-bar
./scripts/install.sh
```

This builds a release `LeanLawBar.app` bundle, copies it to `~/Applications/LeanLawBar.app`, installs a `LaunchAgent` at `~/Library/LaunchAgents/com.intothederk.leanlawbar.plist`, and starts it in the menu bar.

Configuration and run logs live under:

- `~/Library/Application Support/LeanLawBar/config.json`
- `~/Library/Application Support/LeanLawBar/history.json`
- `~/Library/Application Support/LeanLawBar/logs/`

To uninstall:

```bash
./scripts/uninstall.sh
```
