#!/bin/bash
set -eu
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p build
swift test
swift build -c release
app=build/Kumio.app
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Kumio" "$app/Contents/MacOS/Kumio"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
xcrun swiftc Sources/BrowserUI/LeafMark.swift Tools/main.swift -o build/make-icon
build/make-icon build/Kumio.iconset
iconutil -c icns build/Kumio.iconset -o "$app/Contents/Resources/Kumio.icns"
cp build/Kumio.iconset/icon_512x512.png "$app/Contents/Resources/DockLeaf.png"
bash Tools/check-icon.sh "$app"
codesign --force --sign - --entitlements Kumio.entitlements "$app"
codesign --verify --strict "$app"
