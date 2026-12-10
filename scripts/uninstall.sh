#!/usr/bin/env bash
set -euo pipefail

APP_NAME="LeanLawBar"
LABEL="com.intothederk.leanlawbar"
TARGET_APP="$HOME/Applications/$APP_NAME.app"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"

USER_UID="$(id -u)"
launchctl bootout "gui/$USER_UID/$LABEL" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
rm -f "$PLIST_PATH"
rm -rf "$TARGET_APP"
echo "Uninstalled $APP_NAME and removed LaunchAgent $LABEL"
