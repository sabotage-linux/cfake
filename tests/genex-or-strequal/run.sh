#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
[ "$(cat "$T/b/on.txt")" = "-fexceptions" ] || { echo "on=[$(cat "$T/b/on.txt")] want -fexceptions"; exit 1; }
[ "$(cat "$T/b/unset.txt")" = "-fno-exceptions" ] || { echo "unset=[$(cat "$T/b/unset.txt")] want -fno-exceptions"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
[ "$(cat "$T/b2/on.txt")" = "-fexceptions" ] || { echo "interp on wrong"; exit 1; }
echo "genex-or-strequal OK"
