#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
if grep -q '\$<' "$T/b/Makefile"; then echo "FAIL leaked genex in output name"; exit 1; fi
grep -q "libmylib.a" "$T/b/Makefile"
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "output-name-genex tests OK ($T)"
