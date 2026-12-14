#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
CFAKE_FIND_BASIC=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "FBK ZLIB_FOUND=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "LIBRARIES=-" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -x "$T/b/t" || { echo "FBK binary missing"; cat "$T/build.log"; exit 1; }
echo "findpkg-fallback-knob OK"
