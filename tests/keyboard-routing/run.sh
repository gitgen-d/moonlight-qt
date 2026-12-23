#!/bin/sh
set -eu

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
bash -n ../../scripts/generate-dmg.sh

if [ "$(uname -s)" = Darwin ]; then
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
    lipo "$helper" -verify_arch arm64 x86_64
    status=0
    "$helper" || status=$?
    test "$status" -eq 77
    echo "Unsigned launch denied as expected"

    "$compiler" -std=c++17 -Wall -Wextra -Wpedantic smoke.cpp \
        ../../app/streaming/input/mackeyboard.cpp \
        -framework IOKit -framework CoreFoundation -framework CoreGraphics -o "$build/smoke"
    "$build/smoke"
fi
