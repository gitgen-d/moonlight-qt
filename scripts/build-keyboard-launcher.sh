#!/bin/bash
# Usage: build-keyboard-launcher.sh /signed/Moonlight-Keyboard.app "/new/Moonlight Keyboard Start.app"
# Build on macOS after signing a trusted keyboard_portable bundle. Neither
# the signed input nor any existing launcher is modified or launched.
set -euo pipefail
unset CDPATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

fail() {
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

[[ $# -eq 2 ]] || fail "Supply a signed keyboard app and a new launcher .app path."
[[ $EUID -ne 0 ]] || fail "Run as your normal user."
src=$(cd "$(dirname "$0")/keyboard-launcher" && pwd -P)
app=${1%/}
out=${2%/}
parent=${out%/*}
[[ $app == /*.app && $out == /*.app && -d $app && -d $parent ]] ||
    fail "Use absolute .app paths and an existing output directory."
[[ $app == "$(realpath "$app")" && $parent == "$(realpath "$parent")" ]] ||
    fail "Use physical paths without symlinks or relative components."
[[ ! -e $out && ! -L $out ]] || fail "Output already exists."
[[ -O $parent ]] && (( (8#$(stat -f '%Lp' "$parent") & 022) == 0 )) ||
    fail "Choose an output directory you own that others cannot write to."
ancestor=$parent
while [[ -n $ancestor ]]; do
    [[ ! $ancestor -ef $app ]] || fail "Output cannot be inside the signed input."
    ancestor=${ancestor%/*}
done

info=$app/Contents/Info.plist
app_id=com.moonlight-stream.Moonlight
helper_id=io.github.gitgen-d.moonlight.keyboard
helper=$app/Contents/Library/LaunchServices/$helper_id
[[ $(plutil -extract MLKeyboardPortable raw -expect bool -o - "$info") == true &&
   $(plutil -extract CFBundleIdentifier raw -o - "$info") == "$app_id" &&
   $(plutil -extract CFBundleExecutable raw -o - "$info") == Moonlight ]] ||
    fail "Expected the dedicated keyboard_portable build."
[[ -x $helper && $helper == "$(realpath "$helper")" ]] || fail "Missing embedded helper."

# Derive the launcher's pin from the verified app, never from an environment
# variable or the current user's keychain. Match the XPC peer restrictions.
codesign --verify --deep --strict --all-architectures "$app"
team=$(codesign --display --verbose=4 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[[ $team =~ ^[A-Z0-9]{10}$ ]] || fail "Sign the app and helper with an Apple identity first."
check_peer() {
    local rule="anchor apple generic and identifier \"$2\" and certificate leaf[subject.OU] = \"$team\""
    rule+=' and !(entitlement["com.apple.security.get-task-allow"] exists)'
    rule+=' and !(entitlement["com.apple.security.cs.disable-library-validation"] exists)'
    rule+=' and !(entitlement["com.apple.security.cs.allow-dyld-environment-variables"] exists)'
    codesign --verify --strict --all-architectures -R "=$rule" "$1"
}
check_peer "$app" "$app_id"
check_peer "$helper" "$helper_id"

plutil -lint "$src/Info.plist"
mkdir -m 700 "$out"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources/Source"
cp "$src/Info.plist" "$out/Contents/"
cp "$src/Start.icns" "$out/Contents/Resources/"
cp "$src/Start.m" "$out/Contents/Resources/Source/"
exe=$out/Contents/MacOS/Start
xcrun clang -fobjc-arc -mmacosx-version-min=13.0 -O2 -Wall -Wextra \
    -arch arm64 -arch x86_64 -DML_SIGNER_TEAM="\"$team\"" \
    "$out/Contents/Resources/Source/Start.m" -framework AppKit -framework Security -o "$exe"

# This is a local ad-hoc build. The owner can re-sign the whole launcher
# with the same Apple identity as the app before transferring it.
codesign --force --options runtime --sign - "$out"
codesign --verify --deep --strict --all-architectures "$out"
for arch in arm64 x86_64; do
    lipo "$exe" -verify_arch "$arch"
    details=$(codesign --display --verbose=4 --arch "$arch" "$out" 2>&1)
    [[ $details == *'Signature=adhoc'* && $details == *'(adhoc,runtime)'* ]] ||
        fail "Missing ad-hoc hardened runtime signature for $arch."
done
echo "Verified universal keyboard launcher"
