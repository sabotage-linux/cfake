#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "cfake;-E;echo" "$T/b/Makefile" && { echo "semicolon command leaked"; exit 1; } || true
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/mylib_autogen/ui_property_check_timestamp" || { echo "missing timestamp"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
make -C "$T/b2" -j4 > "$T/build2.log" 2>&1 || { cat "$T/build2.log"; exit 1; }
echo "genex-if-command OK"
