#!/bin/sh -e
# Build dist/miinii.app. MAC_SIGN_ID names the signing certificate (default: ad hoc).
cd "$(dirname "$0")/.."
# Without debug entries, which name where it was built: the helper has to be the same from any directory.
swift build -c release -Xlinker -S
app=dist/miinii.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
products=$(swift build -c release --show-bin-path)
cp "$products/miinii" "$app/Contents/MacOS/"
cp "$products/miinii-fand" "$app/Contents/Helpers/"
cp scripts/fand-root.sh "$app/Contents/Resources/"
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
strip -x "$app/Contents/MacOS/miinii" "$app/Contents/Helpers/miinii-fand"
# Always ad hoc: a certificate signs the time too, and the app would see an update in every build.
codesign --force --sign - --identifier io.github.joonhoekim.miinii-fand "$app/Contents/Helpers/miinii-fand"
codesign --force --sign "${MAC_SIGN_ID:--}" "$app"
echo "built $app"
