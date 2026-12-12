#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -A3 "exe1.dir/main.cpp.o:" "$T/b/Makefile" | grep -a -q -- "-fexceptions" || { echo "exe object lacks -fexceptions via INTERFACE bare form"; grep -a "lib.cpp.o:" -A3 "$T/b/Makefile" | head -8; exit 1; }
grep -a -A3 "mylib.dir/lib.cpp.o:" "$T/b/Makefile" | grep -a -q -- "-fexceptions" || { echo "object lacks -fexceptions"; grep -a "lib.cpp.o:" -A3 "$T/b/Makefile" | head -5; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -A3 "exe1.dir/main.cpp.o:" "$T/b2/Makefile" | grep -a -q -- "-fexceptions" || { echo "interp exe object lacks -fexceptions"; exit 1; }
echo "genex-tp-bare OK"
