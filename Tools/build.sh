#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/App/Muse Glimmer.app"
mkdir -p build/cache "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15" -module-cache-path "$PWD/build/cache" \
    -I"$(xcrun --show-sdk-path)/usr/include/libxml2" -O -whole-module-optimization Sources/*.swift -o build/MuseGlimmer
swift -module-cache-path "$PWD/build/cache" Tools/MakeIcon.swift build/AppIcon.iconset "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
# Record where the trusted sibling was built, independent of where the app is moved.
server="$(cd .. && pwd -P)/llama.cpp/build/bin/llama-server"
if [ -x "$server" ]; then
    plutil -insert LocalLlamaServer -string "$server" "$app/Contents/Info.plist"
fi
install -m 755 build/MuseGlimmer "$app/Contents/MacOS/MuseGlimmer"
# Documents sync can attach Finder metadata to the generated bundle before signing.
xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --timestamp=none "$app"
codesign --verify "$app"
printf '%s\n' "$app"
