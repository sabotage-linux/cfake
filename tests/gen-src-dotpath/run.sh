#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t" && exit 1 || test $? -eq 7
echo "gen-src-dotpath tests OK ($T)"
