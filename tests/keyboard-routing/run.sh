#!/bin/sh
set -eu
unset CDPATH

cd "$(dirname "$0")"
build="$(mktemp -d "${TMPDIR:-/tmp}/moonlight-keyboard.XXXXXXXX")"
trap 'rm -rf "$build"' EXIT
trap 'exit 1' HUP INT TERM

compiler="${CXX:-c++}"
"$compiler" -std=c++17 -Wall -Wextra -Wpedantic test.cpp -o "$build/test"
"$build/test"
"$compiler" -std=c++17 -Wall -Wextra -Wpedantic identity.cpp -o "$build/identity"
"$build/identity"

"$compiler" -std=c++17 -Wall -Wextra -Wpedantic lease.cpp -o "$build/lease"
"$build/lease"
bash -n ../../scripts/sign-keyboard-app.sh
bash -n ../../scripts/build-keyboard-helper.sh
bash -n ../../scripts/build-keyboard-launcher.sh
bash -n ../../scripts/init-keyboard-profile.sh
bash -n ../../scripts/generate-dmg.sh

if [ "$(uname -s)" = Darwin ]; then
    "$compiler" -Wall -Wextra -fobjc-arc -mmacosx-version-min=13.0 -fsyntax-only \
        -DML_SIGNER_TEAM='"TESTTEAM01"' ../../scripts/keyboard-launcher/Start.m
    # Exercise first-run setup without using the real user's profile.
    (
        HOME="$(cd "$build" && pwd -P)/Test Account"
        export HOME
        parent="$HOME/Library/Application Support"
        profile="$parent/Moonlight-Keyboard"
        ini="$profile/moonlight-stream.com/Moonlight.ini"
        mkdir -p "$parent" "$HOME/other/Moonlight-Keyboard"
        CDPATH="$HOME/other" bash ../../scripts/init-keyboard-profile.sh
        test ! -e "$HOME/other/Moonlight-Keyboard/portable.dat"
        test "$(stat -f '%Lp' "$profile")" = 700
        test "$(stat -f '%Lp' "$profile/moonlight-stream.com")" = 700
        test "$(stat -f '%Lp' "$ini")" = 600
        test "$(stat -f '%Lp' "$profile/portable.dat")" = 600
        grep -q '^windowmode=2$' "$ini"
        echo 'untouched=true' >> "$ini"
        if bash ../../scripts/init-keyboard-profile.sh 2>/dev/null; then exit 1; fi
        grep -q '^untouched=true$' "$ini"
        mv "$profile" "$parent/saved"
        ln -s "$parent/saved" "$profile"
        if bash ../../scripts/init-keyboard-profile.sh 2>/dev/null; then exit 1; fi
        grep -q '^untouched=true$' "$ini"
    )
    src=../../app/streaming/input
    "$compiler" -std=c++17 -Wall -Wextra -mmacosx-version-min=13.0 -fsyntax-only "$src/keyboardhelper.mm"
    "$compiler" -std=c++17 -Wall -Wextra -mmacosx-version-min=13.0 -fobjc-arc \
        xpc.mm -framework Foundation -framework Security -o "$build/xpc"
    "$build/xpc"
    for identifier in com.moonlight-stream.Moonlight io.github.gitgen-d.moonlight.keyboard; do
        cp "$build/xpc" "$build/test-adhoc"
        codesign --force --sign - --identifier "$identifier" "$build/test-adhoc"
        "$build/test-adhoc"
    done

    "$compiler" -std=c++17 -Wall -Wextra -mmacosx-version-min=13.0 -fobjc-arc \
        helper-session.mm -framework Foundation -framework CoreFoundation \
        -framework Security -framework SystemConfiguration -o "$build/helper-session"
    "$build/helper-session"

    # Never register or start a privileged service on CI.
    mkdir -p "$build/Moonlight.app/Contents"
    bash ../../scripts/build-keyboard-helper.sh "$build/Moonlight.app"
    helper="$build/Moonlight.app/Contents/Library/LaunchServices/io.github.gitgen-d.moonlight.keyboard"
    for arch in arm64 x86_64; do
        lipo "$helper" -verify_arch "$arch"
    done
    status=0
    "$helper" || status=$?
    test "$status" -eq 77
    echo "Unsigned launch denied as expected"

    # A developer's real keyboards may share a serial. This metadata-only
    # test must never persist collisions into the user's preferences.
    "$compiler" -std=c++17 -Wall -Wextra -Wpedantic -DMOONLIGHT_HID_ENUMERATION_TEST smoke.cpp \
        ../../app/streaming/input/mackeyboard.cpp \
        -framework IOKit -framework CoreFoundation -framework CoreGraphics -o "$build/smoke"
    "$build/smoke"
fi
