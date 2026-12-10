#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
if grep -q "BUILD_INTERFACE" "$T/b/Makefile"; then echo "FAIL leaked genex"; exit 1; fi
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "genex-buildiface tests OK ($T)"
