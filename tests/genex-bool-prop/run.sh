#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
[ "$(cat "$T/b/unset.txt")" = "NO" ] || { echo "unset=[$(cat "$T/b/unset.txt")] want NO"; exit 1; }
[ "$(cat "$T/b/off.txt")" = "NO" ] || { echo "off=[$(cat "$T/b/off.txt")] want NO"; exit 1; }
[ "$(cat "$T/b/on.txt")" = "YES" ] || { echo "on=[$(cat "$T/b/on.txt")] want YES"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
[ "$(cat "$T/b2/off.txt")" = "NO" ] || { echo "interp off wrong"; exit 1; }
echo "genex-bool-prop OK"
