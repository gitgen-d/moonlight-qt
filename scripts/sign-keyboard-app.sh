#!/bin/bash
# Personal testing only. Sign a fresh copy of a trusted CI build, never the input.
# Verify the artifact's origin first. An ad-hoc signature alone proves no identity.
# Usage: sign-keyboard-app.sh /path/Moonlight.app /new/Moonlight.app "Apple Development: …"
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

fail() {
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

[[ $# -eq 3 ]] || fail "Supply the source .app, a new output .app and the signing identity."
[[ $EUID -ne 0 ]] || fail "Run as your normal user."
src=${1%/}
out=${2%/}
identity=$3
parent=${out%/*}
app_id=com.moonlight-stream.Moonlight
helper_id=io.github.gitgen-d.moonlight.keyboard
program=Contents/Library/LaunchServices/$helper_id

[[ $src == /*.app && $out == /*.app && -d $src && -d $parent ]] ||
    fail "Use absolute .app paths and an existing output directory."
[[ $src == "$(realpath "$src")" && $parent == "$(realpath "$parent")" ]] ||
    fail "Use physical paths without symlinks or relative components."
[[ ! -e $out && ! -L $out ]] || fail "Output already exists."
[[ -O $parent ]] && (( (8#$(stat -f '%Lp' "$parent") & 022) == 0 )) ||
    fail "Choose an output directory you own that others cannot write to."
# Also catch case aliases on a case-insensitive volume.
ancestor=$parent
while [[ -n $ancestor ]]; do
    [[ ! $ancestor -ef $src ]] || fail "Output cannot be inside the source app."
    ancestor=${ancestor%/*}
done

# Select a single valid identity by exact keychain name or fingerprint, not a substring.
key=$(security find-identity -v -p codesigning | awk -F '"' -v wanted="$identity" '
    $2 ~ /^(Apple Development|Developer ID Application): / {
        split($1, columns, " ")
        if ($2 == wanted || columns[2] == wanted) print columns[2]
    }')
[[ $key =~ ^[[:xdigit:]]{40}$ ]] || fail "Choose one valid Apple Development or Developer ID Application identity."

check_bundle() {
    local app=$1 plist=$1/Contents/Library/LaunchDaemons/$helper_id.plist
    # Qt frameworks contain relative symlinks. Reject links outside this copy and special files.
    find "$app" ! -type d ! -type f -print0 |
        while IFS= read -r -d '' item; do
            [[ -L $item && "$(realpath "$item")" == "$app/"* ]] || fail "Unsafe bundle entry."
        done
    [[ -f $app/$program && -x $app/$program && "$(realpath "$app/$program")" == "$app/$program" ]] ||
        fail "Expected the embedded keyboard helper."
    [[ $(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist") == "$app_id" &&
       $(plutil -extract Label raw -o - "$plist") == "$helper_id" &&
       $(plutil -extract BundleProgram raw -o - "$plist") == "$program" ]] ||
        fail "Unexpected app or launch daemon metadata."
    [[ $(/usr/libexec/PlistBuddy -c "Print :MachServices:$helper_id" "$plist") == true &&
       $(plutil -convert xml1 -o - "$plist" | grep -c '<key>') -eq 4 ]] ||
        fail "Unexpected daemon services or launch options."
    codesign --verify --deep --strict --all-architectures "$app"
}

check_bundle "$src"
# Reserve the output atomically. On error leave this copy for inspection.
mkdir -m 700 "$out"
ditto "$src" "$out"
check_bundle "$out"

sign_item() {
    codesign --force --options runtime --sign "$key" "$@"
}

find "$out/Contents" -depth \( -type f -name '*.dylib' -o -type d -name '*.framework' \) -print0 |
    while IFS= read -r -d '' item; do
        sign_item "$item" || exit 1
    done
sign_item --identifier "$helper_id" "$out/$program"
sign_item --identifier "$app_id" "$out"

team=$(codesign --display --verbose=4 "$out" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[[ $team =~ ^[A-Z0-9]{10}$ ]] || fail "Missing signing Team ID."
verify_peer() {
    codesign --verify --strict --all-architectures \
        -R "=anchor apple generic and identifier \"$2\" and certificate leaf[subject.OU] = \"$team\"" "$1"
}
verify_peer "$out/$program" "$helper_id"
verify_peer "$out" "$app_id"
codesign --verify --deep --strict --all-architectures "$out"
printf 'Verified the app and keyboard helper for team %s in %s\n' "$team" "$out"
