#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${LEANLAWBAR_REPO:-https://github.com/IntoTheDerk/lean-law-bar.git}"
TARGET_REF="${LEANLAWBAR_REF:-main}"
CACHE_DIR="$HOME/Library/Caches/LeanLawBar/updater/src"
APP_EXE="$HOME/Applications/LeanLawBar.app/Contents/MacOS/LeanLawBar"

# Validate overrides defensively against option injection or whitespace
if [[ -z "$REPO_URL" || "$REPO_URL" == -* || "$REPO_URL" =~ [[:space:]\;\|\&\$\`\"\'\<\>\\] ]] \
   || ! [[ "$REPO_URL" =~ ^(https://|ssh://|git@) ]]; then
  echo "Error: Invalid LEANLAWBAR_REPO URL: $REPO_URL" >&2
  exit 1
fi

if [[ -z "$TARGET_REF" || "$TARGET_REF" == -* || "$TARGET_REF" =~ [[:space:]\;\|\&\$\`\"\'\<\>\\] ]]; then
  echo "Error: Invalid LEANLAWBAR_REF: $TARGET_REF" >&2
  exit 1
fi

# Verify macOS 13+ (Ventura or later)
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: LeanLawBar requires macOS 13.0 or later." >&2
  exit 1
fi

OS_MAJOR="$(sw_vers -productVersion 2>/dev/null | cut -d. -f1 || echo 0)"
if [[ "$OS_MAJOR" -lt 13 ]] 2>/dev/null; then
  echo "Error: LeanLawBar requires macOS 13.0 (Ventura) or later (found $(sw_vers -productVersion 2>/dev/null))." >&2
  exit 1
fi

# Verify Xcode Command Line Tools (git + swift)
if ! command -v git >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "Error: 'git' and 'swift' (Xcode Command Line Tools) are required." >&2
  echo "Install them with: xcode-select --install" >&2
  exit 1
fi

echo "Syncing LeanLawBar ($TARGET_REF) from $REPO_URL..."
mkdir -p "$CACHE_DIR"
if [[ ! -d "$CACHE_DIR/.git" ]]; then
  git -C "$CACHE_DIR" init -q
  git -C "$CACHE_DIR" remote add origin "$REPO_URL"
else
  git -C "$CACHE_DIR" remote set-url origin "$REPO_URL"
fi

GIT_TERMINAL_PROMPT=0 git -C "$CACHE_DIR" fetch --depth 1 origin "$TARGET_REF"

if [[ "$TARGET_REF" =~ ^refs/tags/ ]] || [[ "$TARGET_REF" =~ ^v[0-9] ]]; then
  git -C "$CACHE_DIR" checkout -q --force FETCH_HEAD
  TAG_NAME="${TARGET_REF#refs/tags/}"
  if [[ "$TAG_NAME" =~ ^v[0-9] ]]; then
    git -C "$CACHE_DIR" tag -f "$TAG_NAME" HEAD >/dev/null 2>&1 || true
  fi
else
  BRANCH_NAME="${TARGET_REF#refs/heads/}"
  git -C "$CACHE_DIR" checkout -q -f -B "$BRANCH_NAME" FETCH_HEAD 2>/dev/null \
    || git -C "$CACHE_DIR" checkout -q --force FETCH_HEAD
fi

# Preserve SwiftPM .build cache and dist across seamless updates
git -C "$CACHE_DIR" clean -q -fd --exclude=.build --exclude=dist

"$CACHE_DIR/scripts/install.sh"

echo ""
if [[ -x "$APP_EXE" ]]; then
  "$APP_EXE" --version || true
fi
echo "Look for the gavel icon in your macOS menu bar — LeanLawBar starts paused at 0 token burn."
