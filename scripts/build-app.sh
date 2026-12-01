#!/bin/sh -e
# Build dist/miinii.app. MAC_SIGN_ID names the signing certificate (default: ad hoc).
cd "$(dirname "$0")/.."
swift build -c release
app=dist/miinii.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/miinii" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.joonhoekim.miinii</string>
  <key>CFBundleName</key><string>miinii</string>
  <key>CFBundleExecutable</key><string>miinii</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
strip -x "$app/Contents/MacOS/miinii"
codesign --force --sign "${MAC_SIGN_ID:--}" "$app"
echo "built $app"
