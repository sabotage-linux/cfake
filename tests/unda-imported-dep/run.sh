#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "mylib.dir/lib.cpp.o:.*gen_target" "$T/b/Makefile" || { echo "object rule lacks gen_target dep"; grep -a "lib.cpp.o:" "$T/b/Makefile" | head -2; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/gen.txt" || { echo "missing gen.txt"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -q "mylib.dir/lib.cpp.o:.*gen_target" "$T/b2/Makefile" || { echo "interp object rule lacks gen_target dep"; exit 1; }
echo "unda-imported-dep OK"
