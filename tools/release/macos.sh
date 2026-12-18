#!/usr/bin/env bash
# Assemble both CPU slices into a single drag-to-Applications disk image.
set -euo pipefail
version=${1:?expected a release version}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/volume/Shotlet.app"
exe="$app/Contents/MacOS/shotlet"
res="$app/Contents/Resources"
mkdir -p "$res" "$(dirname "$exe")" dist
cp LICENSE "$res/"
lipo -create zig-out/release/{x86_64,aarch64}-macos/bin/shotlet -output "$exe"
lipo "$exe" -verify_arch x86_64 arm64
chmod 755 "$exe"
cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Shotlet</string>
  <key>CFBundleIdentifier</key><string>io.github.midnattsol.Shotlet</string>
  <key>CFBundleExecutable</key><string>shotlet</string>
  <key>CFBundleIconFile</key><string>Shotlet.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Include microphone audio in recordings when requested.</string>
</dict>
</plist>
PLIST
mkdir "$work/Shotlet.iconset"
for size in 16 32 128 256 512; do
    base="$work/Shotlet.iconset/icon_${size}x${size}"
    sips -z "$size" "$size" assets/icon.png --out "$base.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" assets/icon.png --out "$base@2x.png" >/dev/null
done
iconutil -c icns "$work/Shotlet.iconset" -o "$res/Shotlet.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
[[ $("$exe" --version) == "shotlet $version" ]]
python3 -I tools/check-capture.py "$exe"
ln -s /Applications "$work/volume/Applications"
dmg="dist/Shotlet-v$version-macos-universal.dmg"
hdiutil create -ov -fs HFS+ -volname Shotlet -srcfolder "$work/volume" -format UDZO "$dmg"
hdiutil verify "$dmg"
