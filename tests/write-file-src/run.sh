#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
test -f "$T/b/gen/sub/unit.c" || { echo "written unit missing after configure"; exit 1; }
grep -a "unit.c.o:" "$T/b/Makefile" | grep -a "gen/sub/unit.c" > /dev/null || { echo "obj lacks written unit prereq"; grep -a "unit.c" "$T/b/Makefile" | head -4 | cut -c1-600; exit 1; }
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/wfsrc" || { echo "app rc nonzero"; exit 1; }
echo "write-file-src OK"
