#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b" "$T/stage"
"$REPL" -DCMAKE_BUILD_TYPE=Release -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
if grep -q 'CONFIG' "$T/b/Makefile"; then echo "FAIL leaked CONFIG genex"; exit 1; fi
ls "$T/b"/out_*.pc >/dev/null
make -C "$T/b" -s -j2 >/dev/null
make -C "$T/b" install DESTDIR="$T/stage" >/dev/null
"$T/b/t"
echo "file-generate tests OK ($T)"
