#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "prop-append-string OK" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -a -q "GLOBAL_aabb_END" "$T/conf.log" || { echo "global append string wrong"; cat "$T/conf.log"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -q "GLOBAL_aabb_END" "$T/conf2.log" || { echo "interp global append string wrong"; cat "$T/conf2.log"; exit 1; }
echo "prop-append-string OK"
