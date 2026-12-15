#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="/Applications/屏迹.app"

"$ROOT/scripts/build_app.sh"

if [ ! -f "$HOME/Library/Keychains/ScreenJournal.keychain-db" ]; then
  echo "Note: no local signing identity found. Run scripts/setup_signing.sh once for stable screen-recording permission across updates."
fi

osascript -e 'tell application "屏迹" to quit' >/dev/null 2>&1 || true
pkill -x ScreenJournal >/dev/null 2>&1 || true
sleep 0.5

rm -rf "$TARGET"
ditto "$ROOT/dist/屏迹.app" "$TARGET"
xattr -dr com.apple.quarantine "$TARGET" >/dev/null 2>&1 || true
echo "Installed $TARGET"
open "$TARGET"
