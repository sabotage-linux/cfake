#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -e "$D/b/dri.so" || { echo "missing dri.so (empty PREFIX)"; ls "$D/b" || true; exit 1; }
test -e "$D/b/libnormal.so" || { echo "missing libnormal.so (default PREFIX lib)"; ls "$D/b" || true; exit 1; }
echo PASS
