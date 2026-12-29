#!/bin/sh
# Builds "build/Pips.app". Set SIGN_ID to a signing identity to keep folder permissions between rebuilds.
# "./build.sh zip" makes build/Pips.zip instead, a copy to share that runs on Apple silicon and Intel Macs.
set -e
cd "$(dirname "$0")"
if [ "$1" = zip ]; then
    set -- --arch arm64 --arch x86_64 --scratch-path .build/universal
    app="build/zip/Pips.app"
else
    set --
    app="build/Pips.app"
fi
swift build -c release "$@"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release "$@" --show-bin-path)/Pips" "$app/Contents/MacOS/"
cp Icon/Pips.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.mingeun-shin.pips</string>
<key>CFBundleName</key><string>Pips</string>
<key>CFBundleExecutable</key><string>Pips</string>
<key>CFBundleIconFile</key><string>Pips</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSRequiresNativeExecution</key><true/>
</dict></plist>
PLIST
codesign --force --sign "${SIGN_ID:--}" "$app"
if [ "$app" = build/zip/Pips.app ]; then
    rm -f build/Pips.zip
    ditto -c -k --keepParent "$app" build/Pips.zip
    app="build/Pips.zip"
fi
echo "Built $app"
