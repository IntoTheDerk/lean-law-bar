# LeanLawBar

A lightweight, native macOS menu bar control plane for contributing spare AI compute across **Claude Code**, **Gemini (Antigravity CLI `agy`)**, and **Codex** to [`richardsondx/lean-canadian-law`](https://github.com/richardsondx/lean-canadian-law) and the [`law.nshipyard.com`](https://law.nshipyard.com/) ecosystem.

LeanLawBar sits quietly as a clean gavel icon in your macOS menu bar, starts paused (`0 token burn`), compares live **burn vs. weekly pace** per provider, enforces claim/PR/finding rules, and keeps itself up to date over pure Git.

---

## Quick Install (1-Line, Pure Git)

Install directly without manually cloning a repo into your workspace:

```bash
curl -fsSL https://raw.githubusercontent.com/IntoTheDerk/lean-law-bar/main/scripts/bootstrap.sh | bash
```

This syncs a shallow checkout into `~/Library/Caches/LeanLawBar/updater/src`, compiles a stamped release `LeanLawBar.app` directly on your Mac (no Gatekeeper quarantine), installs it to `~/Applications/LeanLawBar.app`, enables login startup (`LaunchAgent`), and warms the incremental cache for seamless in-app updates.

Or clone and install manually:

```bash
git clone https://github.com/IntoTheDerk/lean-law-bar.git
cd lean-law-bar
./scripts/install.sh
```

One-line uninstall (stops the menu bar app + LaunchAgent and removes `~/Library/Caches/LeanLawBar`, preserving your config/logs in `~/Library/Application Support/LeanLawBar`):

```bash
curl -fsSL https://raw.githubusercontent.com/IntoTheDerk/lean-law-bar/main/scripts/uninstall.sh | bash
```

---

## Seamless Pure-Git Updates

LeanLawBar includes an end-to-end self-updater built strictly on `git` and GitHub — zero third-party update servers or Sparkle/binary downloads needed:

- **Version Stamping:** Every `LeanLawBar.app` build embeds `LeanLawBarGitSHA`, `LeanLawBarGitShortSHA`, branch, tag, and build timestamp into `Info.plist` (verified via `--version`).
- **Low-Cost Remote Checks:** Uses `git ls-remote` (`Main branch (latest)` or `Release tags (v*)` channels) on a configurable interval or via **Settings → App Updates (Git) → Check Now**.
- **Isolated Background Builds:** Fetches shallow updates into `~/Library/Caches/LeanLawBar/updater/src` (keeping SwiftPM `.build` warm for fast incremental compiles without ever touching your developer checkouts) and runs `--version` pre-swap verification.
- **Idle-Gated Swap & Crash Rollback:** Waits if any AI agent run is active (`waitingForIdle`), swaps the `.app` bundle via a transient LaunchAgent (`com.intothederk.leanlawbar.updater`), kickstarts the app cleanly, verifies the new PID stays healthy, and automatically rolls back to `.bak` if startup fails.
- **Opt-In Hands-Free Mode:** Enable **Auto-build & install updates when idle** in **Settings** if you want updates applied passively between runs.

---

## Features

- **Unified Control for Claude, Gemini (`agy`), and Codex**
  - Detects local CLI installs, auth status, GitHub CLI (`gh`), Lean 4 (`elan` / `lake`), and `lean-canadian-law` setup in the **Setup** tab, with one-click setup actions (install `agy`, sign in, fork/clone, fetch Justice Canada XML, parse `src-data/cache.json`, build `CaLaw`).
  - Runs each provider headlessly inside an isolated git worktree (`~/Library/Application Support/LeanLawBar/worktrees/...`) and supports sibling provincial repositories + PR head checkouts.

- **Live Quota & Weekly Pace Guard (`Run only when under pace`)**
  - **Claude:** Reads live weekly quota directly from top-level `~/.claude/projects/*/*.jsonl` (`get_usage` snapshots, ignoring subagent floods and `api-request-blob` replays), `claude-usage-bridge.json`, and `~/.claude.json` `cachedUsageUtilization`, with weighted token fallback and calibration.
  - **Gemini (`agy`):** Reads live weekly & 5h quota directly from `agy usage --json` (with metadata-only transcript fallback).
  - **Codex:** Reads live server `rate_limits` (`used_percent`, `window_minutes`, `resets_at`) from `~/.codex/sessions/`.
  - Keeps a configurable reserve cap (default `85%`, preserving `15%` headroom), supports timed overrides (`2h`, `6h`, `24h`, permanent), and shows a crisp burn bar with weekly elapsed needle.

- **Full [`law.nshipyard.com`](https://law.nshipyard.com/) Contribution Parity**
  - Ingests live `site-data.json` and local `docs/judgement-queue.json` (blocks, judgement queue, findings, and 14 jurisdictions).
  - Supports **9 Work Modes** & **14 Editable Prompt Templates**: Claim & Encode (`48h` lease / `14d` ceiling / `statement_hash`), Judgement Queue cross-family verification (Layers `0–7` + `5`-item `notChecked`), PR feedback (`48h` Steward window), Finding Protocol Gates `1–4` (`report.txt`, cross-family determination, confirmed fix + `error-patterns.md`), Layer `5` Adversarial & EN/FR Bilingual `Daoust` checks, 13 non-Quebec provincial structural builds with mandatory Licence Gate, `F5` pending bill linting (`tools/lint_bill.py`), scope proposals, and Civic Showcase templates.
  - Universal Open-Source defaults cover all legal areas and neutral steering, alongside one-click **Focus Presets** in the **Work** tab.

- **Worker + Advisor Defaults & Model Routing (`Models` tab)**
  - Balanced defaults pair **Haiku + Sonnet advisor** (Claude), **Hydrogen + Neon advisor** (Gemini AGY), and **Luna + Sol advisor** (Codex), plus **Quota Saver**, **Max Rigor**, per-role overrides, and optional Stage-2 blind second-reader runs.

- **Single-Hub Control & Passive Auto-Drag Presets**
  - Audits and parks standalone `lean-canadian-law` runners (`~/.claude/burn/state.json`, standalone `/burn` skill, matching Gemini sidecars, Codex automations, competing LaunchAgents).
  - Auto-Drag presets (**Steady Pace**, **End-of-Week Sweep**, **Night Owl**, **Continuous Drain**, **Custom**) with 5h burst guard, watchdog timeouts, failure backoff, optional AC-power guard, and hourly `upstream/main` maintenance.

---

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode Command Line Tools (`xcode-select --install` provides `git` + `swift`)
- GitHub CLI (`gh`), `python3`, and `elan` / Lean `4.23.0` (one-click setup helpers included in the **Setup** tab)
- One or more agent CLIs: `claude`, `agy`, `codex`

---

## Configuration & Logs

- Config: `~/Library/Application Support/LeanLawBar/config.json`
- Run history: `~/Library/Application Support/LeanLawBar/history.json`
- Prompt overrides: `~/Library/Application Support/LeanLawBar/prompts/`
- App, run, & updater logs: `~/Library/Logs/LeanLawBar.log` and `~/Library/Application Support/LeanLawBar/logs/`
- Updater build cache: `~/Library/Caches/LeanLawBar/updater/`
