#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "alpha one" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -a -q "beta two" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -q "alpha one" "$T/conf2.log" || { cat "$T/conf2.log"; exit 1; }
grep -a -q "beta two" "$T/conf2.log" || { cat "$T/conf2.log"; exit 1; }
echo "eval-defer-twice OK"
