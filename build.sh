#!/bin/bash
# Builds HabitGate.app into ./build
set -euo pipefail
cd "$(dirname "$0")"
# xcodebuild (rather than `swift build`) so the compiler also records the App Intents' constant values.
D="$PWD/Intents-build"
xcodebuild -quiet -scheme HabitGate -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$D/dd" build
# Turn those into Metadata.appintents, which is how Shortcuts and Spotlight find HabitGate's actions.
ls "$PWD"/Sources/HabitGate/*.swift > "$D/sources.txt"
find "$D/dd/Build/Intermediates.noindex" -name "*.swiftconstvalues" > "$D/constvals.txt"
rm -rf "$D/out" && mkdir -p "$D/out"
xcrun appintentsmetadataprocessor --output "$D/out" \
  --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name HabitGate \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
  --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
  --source-file-list "$D/sources.txt" --swift-const-vals-list "$D/constvals.txt" \
  --no-app-shortcuts-localization --force --quiet-warnings 2>/dev/null

APP=build/HabitGate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$D/dd/Build/Products/Release/HabitGate" "$APP/Contents/MacOS/HabitGate"
# SwiftPM stamps the binary with the deployment target as its SDK version, so macOS would run it in the
# old compatibility look. Record the real SDK so macOS 26+ draws Liquid Glass (floating sidebar, glass toolbar).
xcrun vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace \
  -output "$APP/Contents/MacOS/HabitGate" "$APP/Contents/MacOS/HabitGate"
cp -R "$D/out/Metadata.appintents" "$APP/Contents/Resources/"
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>HabitGate</string>
  <key>CFBundleDisplayName</key><string>HabitGate</string>
  <key>CFBundleIdentifier</key><string>local.habitgate</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>HabitGate</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocationUsageDescription</key><string>Vacation mode checks which city this Mac is in, so locks can pause while you're away from home. Your location stays on this Mac.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Vacation mode checks which city this Mac is in, so locks can pause while you're away from home. Your location stays on this Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>HabitGate reads the current browser tab to track website time and block distracting sites until your habits are done.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>local.habitgate</string>
    <key>CFBundleURLSchemes</key><array><string>habitgate</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
echo "Built $APP"
