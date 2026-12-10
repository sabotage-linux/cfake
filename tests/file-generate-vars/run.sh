#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b" "$T/stage" "$T/prefix"
"$REPL" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$T/prefix" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
grep -q "prefix=$T/prefix" "$T/b"/out_*.pc
grep -q -- "-lmylib" "$T/b"/out_*.pc
if grep -q '\$<' "$T/b"/out_*.pc; then echo "FAIL genex leaked in pc"; exit 1; fi
make -C "$T/b" -s -j2 >/dev/null
make -C "$T/b" install DESTDIR="$T/stage" >/dev/null
"$T/b/t"
echo "file-generate-vars tests OK ($T)"
