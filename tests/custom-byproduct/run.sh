#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*);; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -q "gen.cpp:" "$D/b/Makefile" || { echo "missing byproduct rule for gen.cpp"; grep -a "gen.cpp" "$D/b/Makefile" | head -n 5; exit 1; }
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
"$D/b/bp" || exit 1
echo PASS
