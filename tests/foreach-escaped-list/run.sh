#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "FEL len=2" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "FEL legacy dep=\[Qt6;6.11.3\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "FEL items dep=\[QtCore;6.11.3\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "foreach-escaped-list OK"
