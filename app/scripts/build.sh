#!/bin/bash
# Builds the app bundle and the files you hand out.
#
#   scripts/build.sh              universal (Apple Silicon + Intel), ad-hoc signed
#   scripts/build.sh --native     this Mac's architecture only (faster)
#   scripts/build.sh --install    also copy it to /Applications and open it
#
# Optional, to run on other Macs without the Gatekeeper prompt (needs an Apple
# Developer ID):
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE=your-notarytool-profile scripts/build.sh
# (create the profile once: xcrun notarytool store-credentials your-notarytool-profile)
#
# PRODUCT and BUNDLE_ID can be overridden from the environment.
#
# Output, in build/:  <Product Name>.app, <Product-Name>-<version>.zip and .dmg
set -euo pipefail
cd "$(dirname "$0")/.."

NATIVE=0 INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --native) NATIVE=1 ;;
    --install) INSTALL=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

PRODUCT="${PRODUCT:-Claude Profiles}"
BUNDLE_ID="${BUNDLE_ID:-local.claude-profiles}"
VERSION=$(tr -d '[:space:]' < VERSION)
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
EXE=ClaudeProfiles

APP="build/$PRODUCT.app"
ARCHIVE_BASE="build/${PRODUCT// /-}-$VERSION"

echo "==> Compiling ($([ $NATIVE = 1 ] && echo native || echo universal))"
if [ $NATIVE = 1 ]; then
  swift build -c release
  BIN=$(swift build -c release --show-bin-path)/$EXE
else
  swift build -c release --arch arm64 --arch x86_64
  BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$EXE
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"

ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift scripts/make-icon.swift build/icon-1024.png >/dev/null
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

COPYRIGHT="© $(date +%Y)"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$PRODUCT</string>
  <key>CFBundleDisplayName</key><string>$PRODUCT</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>NSAppleEventsUsageDescription</key>
    <string>Claude Profiles hands sign-in links to the Claude profile you pick.</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>$COPYRIGHT</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Ask Claude…</string></dict>
      <key>NSMessage</key><string>askClaude</string>
      <key>NSPortName</key><string>$PRODUCT</string>
      <key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
      <key>NSRequiredContext</key><dict/>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Save as Claude Prompt…</string></dict>
      <key>NSMessage</key><string>savePrompt</string>
      <key>NSPortName</key><string>$PRODUCT</string>
      <key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
      <key>NSRequiredContext</key><dict/>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>New Claude Code Session Here</string></dict>
      <key>NSMessage</key><string>codeHere</string>
      <key>NSPortName</key><string>$PRODUCT</string>
      <key>NSSendFileTypes</key><array><string>public.folder</string><string>public.item</string></array>
      <key>NSRequiredContext</key><dict/>
    </dict>
  </array>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID.launch</string>
      <key>CFBundleURLSchemes</key><array><string>claudeprofiles</string></array>
    </dict>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID.claude-links</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleURLSchemes</key><array><string>claude</string></array>
    </dict>
  </array>
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "==> Packaging"
rm -f "$ARCHIVE_BASE.zip" "$ARCHIVE_BASE.dmg"
if [ -n "${SIGN_IDENTITY:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  ditto -c -k --keepParent "$APP" "$ARCHIVE_BASE.zip"
  xcrun notarytool submit "$ARCHIVE_BASE.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ARCHIVE_BASE.zip"
fi
ditto -c -k --keepParent "$APP" "$ARCHIVE_BASE.zip"
DMG_SRC=build/dmg
rm -rf "$DMG_SRC"; mkdir -p "$DMG_SRC"
cp -R "$APP" "$DMG_SRC/"
ln -s /Applications "$DMG_SRC/Applications"
hdiutil create -quiet -volname "$PRODUCT" -srcfolder "$DMG_SRC" -ov -format UDZO "$ARCHIVE_BASE.dmg"
rm -rf "$DMG_SRC" "$ICONSET"
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --sign "$SIGN_IDENTITY" "$ARCHIVE_BASE.dmg"; fi

echo "Built $APP ($VERSION), $ARCHIVE_BASE.zip and $ARCHIVE_BASE.dmg"

if [ $INSTALL = 1 ]; then
  echo "==> Installing to /Applications"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  sleep 1
  rm -rf "/Applications/$PRODUCT.app"
  cp -R "$APP" "/Applications/"
  open "/Applications/$PRODUCT.app"
fi
