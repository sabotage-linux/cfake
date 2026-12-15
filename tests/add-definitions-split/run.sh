#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
"$T/b/ads2" || { echo "FAIL ads2 run"; exit 1; }
if grep -a -q -- "'--std=c89" "$T/b/Makefile"; then echo "FAIL quoted blob on compile line"; exit 1; fi
grep -a -q -- "-std=c89" "$T/b/Makefile" || { echo "FAIL missing std flag"; exit 1; }
grep -a -q -- "-Wall" "$T/b/Makefile" || { echo "FAIL missing Wall flag"; exit 1; }
echo "add-definitions-split OK"
