#!/bin/bash
# Builds build/SoundQuar.app (release, arm64, ad-hoc signed).
#
# Only for tests of the update path (never for a release), all optional:
#   SQ_TEST_BUILD=1      compile with UPDATE_TEST (the manifest address and key can be replaced from the environment)
#                        into a separate build folder (SQ_SCRATCH, default build/test-swiftpm), so the normal build stays as is
#   SQ_OUT=<folder>      put SoundQuar.app there instead of build/
#   SQ_BUNDLE_ID=<id>    another bundle id (its own settings, never the real com.local.soundquar)
#   SQ_VERSION=<x.y.z>   another version number
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${SQ_VERSION:-0.12.0}"
BUNDLE_ID="${SQ_BUNDLE_ID:-com.local.soundquar}"
OUT="${SQ_OUT:-build}"
if [ "${SQ_TEST_BUILD:-0}" = "1" ]; then
  [ "$BUNDLE_ID" != "com.local.soundquar" ] || { echo "a test build needs SQ_BUNDLE_ID other than com.local.soundquar" >&2; exit 1; }
  SCRATCH="${SQ_SCRATCH:-build/test-swiftpm}"
  swift build -c release --scratch-path "$SCRATCH" -Xswiftc -DUPDATE_TEST
  BIN="$SCRATCH/release/SoundQuar"
else
  swift build -c release
  BIN=".build/release/SoundQuar"
fi

mkdir -p build "$OUT"
swift scripts/make-icon.swift build

APP="$OUT/SoundQuar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SoundQuar"
strip -S "$APP/Contents/MacOS/SoundQuar"          # no debug records: they hold the folders of the computer that built it
cp -R Resources/. "$APP/Contents/Resources/"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SoundQuar</string>
  <key>CFBundleDisplayName</key><string>SoundQuar</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>SoundQuar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP" && echo "codesign OK"
echo "Built $APP $VERSION ($(du -sh "$APP" | cut -f1))"
