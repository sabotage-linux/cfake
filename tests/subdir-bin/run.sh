#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1)
echo "$out" | grep -q "PROJSUB_BIN=$T/b/custombin" || { echo "FAIL absolute bin dir" >&2; echo "$out" >&2; exit 1; }
test ! -d "$T/b/projsub" || { echo "FAIL nested bin dir created" >&2; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/app"
echo "subdir-bin tests OK ($T)"
