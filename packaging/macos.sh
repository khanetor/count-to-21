#!/bin/sh
set -eu

version="$1"
app="Count to 21.app"
iconset="$(mktemp -d)/icon.iconset"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
cp zig-out/bin/count_to_21 "$app/Contents/MacOS/"
cp LICENSE src/assets/*-OFL.txt "$app/Contents/Resources/"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" src/assets/icon.png --out "$iconset/icon_${size}x${size}.png" > /dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/icon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Count to 21</string>
  <key>CFBundleIdentifier</key><string>com.khanetor.count-to-21</string>
  <key>CFBundleExecutable</key><string>count_to_21</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
