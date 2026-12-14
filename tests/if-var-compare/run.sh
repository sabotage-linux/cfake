#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "IVC equal6 true" "$T/conf.log" || { echo "bare var EQUAL failed"; cat "$T/conf.log"; exit 1; }
grep -q "IVC less5 true" "$T/conf.log" || { echo "bare var LESS failed"; exit 1; }
grep -q "IVC braced true" "$T/conf.log" || { echo "braced EQUAL failed"; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "if-var-compare OK"
