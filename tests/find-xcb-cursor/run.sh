#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
# CHROOT_ONLY: needs sabotage rootfs layout; host run skips cleanly.
if [ ! -d /cfake ] && [ ! -d /src ]; then echo "find-xcb-cursor OK (skipped on host)"; exit 0; fi
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-$(cd "$(dirname "$0")/../../.." 2>/dev/null; pwd)/lib/pkgconfig:/lib/pkgconfig}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "FXC found=\[TRUE\] cursor_found=\[TRUE\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "find-xcb-cursor OK"
