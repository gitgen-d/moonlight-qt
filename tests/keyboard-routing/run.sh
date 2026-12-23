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

if [ "$(uname -s)" = Darwin ]; then
    "$compiler" -std=c++17 -Wall -Wextra -Wpedantic smoke.cpp \
        ../../app/streaming/input/mackeyboard.cpp \
        -framework IOKit -framework CoreFoundation -framework CoreGraphics -o "$build/smoke"
    "$build/smoke"
fi
