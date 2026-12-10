#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
make -C "$T/b" -s -j2 >/dev/null
grep -q "hello cfake" "$T/b/out.txt"
echo "script-mode-p tests OK ($T)"
