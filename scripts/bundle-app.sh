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
