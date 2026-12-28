#!/bin/sh
# Builds "build/Pips.app". Set SIGN_ID to a signing identity to keep folder permissions between rebuilds.
set -e
cd "$(dirname "$0")"
swift build -c release
app="build/Pips.app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Pips "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.mingeun-shin.pips</string>
<key>CFBundleName</key><string>Pips</string>
<key>CFBundleExecutable</key><string>Pips</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign "${SIGN_ID:--}" "$app"
echo "Built $app"
