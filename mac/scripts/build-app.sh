#!/bin/bash
# Builds build/SoundQuar.app (release, arm64, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/SoundQuar.app"
swift build -c release

mkdir -p build
swift scripts/make-icon.swift build

rm -rf "build/SoundQuar.app"
mkdir -p "build/SoundQuar.app/Contents/MacOS" "build/SoundQuar.app/Contents/Resources"
cp .build/release/SoundQuar "build/SoundQuar.app/Contents/MacOS/SoundQuar"
cp -R Resources/. "build/SoundQuar.app/Contents/Resources/"
cp build/AppIcon.icns "build/SoundQuar.app/Contents/Resources/AppIcon.icns"

cat > "build/SoundQuar.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SoundQuar</string>
  <key>CFBundleDisplayName</key><string>SoundQuar</string>
  <key>CFBundleIdentifier</key><string>com.local.soundquar</string>
  <key>CFBundleExecutable</key><string>SoundQuar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.7.2</string>
  <key>CFBundleVersion</key><string>0.7.2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "build/SoundQuar.app"
codesign --verify --deep --strict "build/SoundQuar.app" && echo "codesign OK"
echo "Built build/SoundQuar.app ($(du -sh "build/SoundQuar.app" | cut -f1))"
