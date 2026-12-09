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

# macOS ties the Accessibility permission to the code signature. With an ad-hoc signature
# every rebuild looks like a new app and the permission has to be granted again, so sign
# with your own development certificate when you have one (any free Apple ID works in Xcode).
# Override with SIGN_IDENTITY="..." or SIGN_IDENTITY=- for ad-hoc.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
codesign --force --sign "$IDENTITY" --identifier local.dropblip "$APP"
if [ "$IDENTITY" = "-" ]; then
  echo "Signed ad-hoc: after each rebuild, re-enable Dropblip in System Settings → Privacy & Security → Accessibility."
else
  echo "Signed with: $IDENTITY"
fi

echo "Built $APP"
echo "Run it with: open $APP"
