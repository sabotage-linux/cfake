#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/bo"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -qx "wrapper-before prog" "$T/b/out.txt" || { cat "$T/b/out.txt"; exit 1; }
grep -qx "generic prog" "$T/b/out.txt" || { cat "$T/b/out.txt"; exit 1; }
grep -qx "wrapper-after prog" "$T/b/out.txt" || { cat "$T/b/out.txt"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/bo" > "$T/confo.log" 2>&1 || { cat "$T/confo.log"; exit 1; }
grep -qx "wrapper-before prog" "$T/bo/out.txt" || { cat "$T/bo/out.txt"; exit 1; }
grep -qx "generic prog" "$T/bo/out.txt" || { cat "$T/bo/out.txt"; exit 1; }
grep -qx "wrapper-after prog" "$T/bo/out.txt" || { cat "$T/bo/out.txt"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "function-redefine-underscore OK"
