#!/bin/sh
# Builds Dropblip.app (unsigned local build, ad-hoc signed so macOS will run it).
# Usage: scripts/build-app.sh [debug|release]   → build/Dropblip.app
set -eu
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

swift build -c "$CONFIG" --product Dropblip
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Dropblip"

APP=build/Dropblip.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Dropblip"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# A stable ad-hoc identity. Note: macOS ties the Accessibility permission to the signature,
# so after each rebuild you may need to toggle Dropblip off and on again in
# System Settings → Privacy & Security → Accessibility.
codesign --force --sign - --identifier local.dropblip "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
