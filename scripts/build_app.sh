#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/TouchBar.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="$DIST_DIR/TouchBar-Installer.dmg"
ZIP_PATH="$DIST_DIR/TouchBar.zip"
MODULE_CACHE="${TMPDIR:-/tmp}/touchbar_module_cache"
SCRATCH_PATH="${TMPDIR:-/tmp}/touchbar_build"

mkdir -p "$MODULE_CACHE" "$SCRATCH_PATH" "$DIST_DIR"

echo "==> Building TouchBar (release)..."
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" swift build -c release \
  --disable-sandbox \
  --package-path "$ROOT_DIR" \
  --scratch-path "$SCRATCH_PATH" \
  -Xswiftc -module-cache-path -Xswiftc "$MODULE_CACHE" \
  -Xcc -fmodules-cache-path="$MODULE_CACHE"

BIN_PATH="$(CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" swift build -c release --disable-sandbox --package-path "$ROOT_DIR" --scratch-path "$SCRATCH_PATH" --show-bin-path)/TouchBar"

if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Built binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/TouchBar"
chmod +x "$APP_BUNDLE/Contents/MacOS/TouchBar"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

echo "==> Generating app icon..."
swift -module-cache-path "$MODULE_CACHE" -Xcc -fmodules-cache-path="$MODULE_CACHE" \
  "$ROOT_DIR/scripts/generate_icon.swift" "$APP_BUNDLE/Contents/Resources/TouchBar.icns"

# Sign with a stable identity when one exists. macOS ties the Accessibility permission to the
# code signature: an ad-hoc signature changes on every build, so the permission silently stops
# working after each rebuild even though System Settings still shows it switched on.
# Override with SIGN_IDENTITY="Your Identity" or SIGN_IDENTITY=- for ad-hoc.
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
  echo "==> Code signing with a stable identity..."
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  echo "==> Ad-hoc code signing (re-grant Accessibility after each rebuild)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Creating distributable ZIP & DMG..."
rm -rf "$DMG_STAGING" "$DMG_PATH" "$ZIP_PATH"

ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/TouchBar.app"
ln -s /Applications "$DMG_STAGING/Applications"

if hdiutil create -volname "TouchBar" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null 2>&1; then
  DMG_STATUS="$DMG_PATH"
else
  DMG_STATUS="(skipped in sandbox — run ./scripts/build_app.sh in Terminal to also emit TouchBar-Installer.dmg)"
fi
rm -rf "$DMG_STAGING"

echo ""
echo "Build complete!"
echo "  App Bundle : $APP_BUNDLE"
echo "  ZIP Archive: $ZIP_PATH"
echo "  Installer  : $DMG_STATUS"
