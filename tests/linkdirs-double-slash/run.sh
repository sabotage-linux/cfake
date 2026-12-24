#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
line=$(grep -a -A5 "\[LD\] t" "$T/b/Makefile" | grep -a -- "-o t" | head -1)
echo "$line" | grep -q -- "-L//lib" || { echo "FAIL missing -L//lib"; echo "$line"; exit 1; }
echo "$line" | grep -q -- "-L/lib " && { echo "FAIL emitted implicit -L/lib"; echo "$line"; exit 1; }
echo "linkdirs-double-slash OK"
