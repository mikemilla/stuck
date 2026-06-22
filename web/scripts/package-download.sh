#!/usr/bin/env bash
# Builds Stuck.app from source and packages it into web/public/Stuck.zip,
# the artifact the download page serves.
set -euo pipefail

WEB_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$WEB_DIR/.." && pwd)"   # the Stuck project root

echo "Building Stuck (release)…"
swift build --package-path "$ROOT" -c release

APP="$ROOT/Stuck.app"
BIN="$(swift build --package-path "$ROOT" -c release --show-bin-path)/Stuck"

echo "Assembling $APP …"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Stuck"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# Ad-hoc signature so it at least runs locally. For public distribution, re-sign
# with a Developer ID identity and notarize before zipping (see web/README.md).
codesign --force --deep --sign - "$APP" 2>/dev/null || true

mkdir -p "$WEB_DIR/public"
ZIP="$WEB_DIR/public/Stuck.zip"
rm -f "$ZIP"
echo "Zipping → $ZIP"
( cd "$ROOT" && ditto -c -k --sequesterRsrc --keepParent "Stuck.app" "$ZIP" )

echo "Done. $(du -h "$ZIP" | cut -f1) → public/Stuck.zip"
