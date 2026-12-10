#!/usr/bin/env bash
set -euo pipefail

APP_NAME="LeanLawBar"
LABEL="com.intothederk.leanlawbar"
UPDATER_LABEL="com.intothederk.leanlawbar.updater"
TARGET_APP="$HOME/Applications/$APP_NAME.app"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
CACHE_DIR="$HOME/Library/Caches/LeanLawBar"

USER_UID="$(id -u)"
launchctl bootout "gui/$USER_UID/$UPDATER_LABEL" 2>/dev/null || true
launchctl bootout "gui/$USER_UID/$LABEL" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
rm -f "$PLIST_PATH"
rm -rf "$TARGET_APP" "$CACHE_DIR"

echo "Uninstalled $APP_NAME, removed LaunchAgent $LABEL, and cleared $CACHE_DIR."
echo "Your config and logs (if any) remain preserved under: $HOME/Library/Application Support/$APP_NAME"
