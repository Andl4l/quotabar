#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION="1.0.0"
APP_NAME="QuotaBar"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
DMG_NAME="QuotaBar-${VERSION}-arm64.dmg"
DMG_PATH="$BUILD_DIR/${DMG_NAME}"
INSTALL_APP="/Applications/${APP_NAME}.app"
TMP_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

mkdir -p "$BUILD_DIR"

echo "==> Generating icon..."
BASE_PNG="$TMP_DIR/icon_1024.png"
ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
swift "$SCRIPT_DIR/make_icon.swift" "$BASE_PNG"

for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$BASE_PNG" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z "$sz2" "$sz2" "$BASE_PNG" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$TMP_DIR/AppIcon.icns"

echo "==> Compiling Swift sources..."
swiftc -O -target arm64-apple-macosx13.0 \
  -framework Cocoa -framework SwiftUI -framework Security \
  "$PROJECT_DIR"/Sources/*.swift \
  -o "$TMP_DIR/QuotaBar"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$TMP_DIR/QuotaBar" "$APP_BUNDLE/Contents/MacOS/QuotaBar"
chmod +x "$APP_BUNDLE/Contents/MacOS/QuotaBar"
cp "$TMP_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>QuotaBar</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.andl4l.quotabar</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>QuotaBar</string>
  <key>CFBundleDisplayName</key>
  <string>QuotaBar</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Creating DMG ${DMG_PATH}..."
STAGING="$TMP_DIR/dmg_staging"
mkdir -p "$STAGING"
cp -R "$APP_BUNDLE" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/How to Install.txt" <<'TXT'
QuotaBar v1.0.0 — macOS Menu Bar AI Quota Tracker
=================================================

1. Drag QuotaBar.app into the Applications folder.
2. Launch QuotaBar from Applications or Spotlight.
3. Click the tiny gauge icon in your menu bar.

If macOS says the app is from an unidentified developer:
- Right-click QuotaBar.app -> Open -> Open, OR run in Terminal:
  xattr -cr /Applications/QuotaBar.app

Supported providers:
- Antigravity (via official `agy` CLI)
- OpenRouter (API key stored in macOS Keychain)
- OpenAI API (Admin key, monthly spend vs budget)
- Anthropic API (Admin key, monthly spend vs budget)
- DeepSeek API (account balance)

Website: https://andl4l.github.io/quotabar/
GitHub:  https://github.com/Andl4l/quotabar
TXT

rm -f "$DMG_PATH"
hdiutil create \
  -volname "QuotaBar" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo "==> Installing to ${INSTALL_APP}..."
pkill -TERM QuotaBar 2>/dev/null || true
pkill -TERM AGYQuota 2>/dev/null || true
rm -rf "/Applications/AGY Quota.app" "$HOME/Library/LaunchAgents/com.andreyromas.agyquotabar.plist"
rm -rf "$INSTALL_APP"
cp -R "$APP_BUNDLE" "$INSTALL_APP"

echo "==> SHA256:"
shasum -a 256 "$DMG_PATH"
ls -lh "$DMG_PATH"
echo "RELEASE_BUILD_OK"
