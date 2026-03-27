#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release
APP="$ROOT/Stuck.app"
BIN="$(swift build -c release --show-bin-path)/Stuck"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Stuck"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if command -v codesign >/dev/null 2>&1; then
	codesign --force --deep --sign - "$APP" 2>/dev/null || true
fi
echo "Built $APP"

if ! command -v gum >/dev/null 2>&1; then
	echo "Install gum for the open prompt: brew install gum" >&2
	exit 0
fi

if gum confirm "Open Stuck.app? (quits the running copy first)"; then
	osascript -e 'tell application "Stuck" to quit' 2>/dev/null || true
	# Menu bar / LSUIElement apps sometimes need a moment to exit.
	sleep 0.5
	if pgrep -xq Stuck; then
		killall Stuck 2>/dev/null || true
		sleep 0.3
	fi
	open "$APP"
fi
