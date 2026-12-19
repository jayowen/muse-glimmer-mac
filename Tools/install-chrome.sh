#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
base="$HOME/Library/Application Support"
dir="$base/com.jayowen.MuseGlimmerMac"
hosts="$base/Google/Chrome/NativeMessagingHosts"
host=com.jayowen.muse_glimmer
ext=agjangiacjcajalllmanpdefnlkfocjp
mkdir -p "$dir" "$hosts" build/cache
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15" -module-cache-path "$PWD/build/cache" \
    -parse-as-library -O -D CHROME_HOST Sources/ChromeConnection.swift -o build/MuseChromeHost
codesign --force --sign - --timestamp=none build/MuseChromeHost
install -m 700 build/MuseChromeHost "$dir/MuseChromeHost"
if [ ! -s "$dir/BridgeID" ]; then uuidgen > "$dir/BridgeID"; fi
manifest="build/$host.json"
plutil -create xml1 "$manifest"
plutil -insert name -string "$host" "$manifest"
plutil -insert description -string "Muse Glimmer for Mac" "$manifest"
plutil -insert type -string stdio "$manifest"
plutil -insert path -string "$dir/MuseChromeHost" "$manifest"
plutil -insert allowed_origins -json "[\"chrome-extension://$ext/\"]" "$manifest"
plutil -convert json "$manifest"
install -m 600 "$manifest" "$hosts/$host.json"
printf 'Installed the local bridge. Restart Muse Glimmer, then load this unpacked folder in Chrome:\n%s\n' "$PWD/ChromeExtension"
