#!/bin/bash
# First use only, as the account that will run Moonlight. Never overwrite
# an existing profile or import another machine's pairing credentials.
set -euo pipefail
unset CDPATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
set -C

if [[ $# -ne 0 || $EUID -eq 0 || $UID -ne $EUID || $HOME != /* ]]; then
    echo "Run without arguments as the destination user." >&2
    exit 1
fi
parent="$HOME/Library/Application Support"
if [[ ! -O $HOME || ! -O $parent || ! -d $parent || $(cd -P "$parent" && pwd -P) != "$parent" ]]; then
    echo "Check the home and Application Support directories." >&2
    exit 1
fi

cd -P "$parent"
# Atomic mkdir also rejects dangling links. Do not use mkdir -p here.
if ! mkdir -m 700 Moonlight-Keyboard; then
    echo "No profile created. Keep any existing Moonlight-Keyboard profile." >&2
    exit 1
fi
cd -P ./Moonlight-Keyboard
mkdir -m 700 moonlight-stream.com
: > portable.dat
printf '%s\n' '[General]' 'windowmode=2' 'mouseacceleration=true' \
    'quitAppAfter=false' 'mdns=false' > moonlight-stream.com/Moonlight.ini
echo "Created a new private Moonlight Keyboard profile."
