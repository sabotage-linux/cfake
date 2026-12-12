#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "myforge_autogen/timestamp:" "$T/b/Makefile" || { echo "no timestamp rule"; cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j2 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/myforge_autogen/timestamp" || { echo "no timestamp file"; exit 1; }
test -f "$T/b/list.txt" || { echo "no list"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -q "myforge_autogen/timestamp:" "$T/b2/Makefile" || { echo "no timestamp rule interp"; exit 1; }
make -C "$T/b2" -j2 > "$T/build2.log" 2>&1 || { cat "$T/build2.log"; exit 1; }
echo "automoc-timestamp OK"
