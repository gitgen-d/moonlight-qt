#!/bin/bash
# Build only into a staging app. Registration is an explicit app UI action.
set -euo pipefail
unset CDPATH
[[ $# -eq 1 && -d "$1/Contents" && $1 == *.app ]] || exit 64
src="$(cd "$(dirname "$0")/../app/streaming/input" && pwd)"
library="$1/Contents/Library"
label=io.github.gitgen-d.moonlight.keyboard
plutil -lint "$src/keyboardhelper-info.plist" "$src/$label.plist"
mkdir -p "$library/LaunchServices" "$library/LaunchDaemons"
xcrun clang++ -std=c++17 -fobjc-arc -mmacosx-version-min=13.0 -O2 -Wall -Wextra \
    -arch x86_64 -arch arm64 -DMOONLIGHT_HID_DAEMON \
    "$src/keyboarddaemon.mm" "$src/mackeyboard.cpp" \
    -framework Foundation -framework Security -framework SystemConfiguration \
    -framework IOKit -framework CoreFoundation -framework CoreGraphics \
    -Wl,-sectcreate,__TEXT,__info_plist,"$src/keyboardhelper-info.plist" \
    -o "$library/LaunchServices/$label"
cp "$src/$label.plist" "$library/LaunchDaemons/$label.plist"
