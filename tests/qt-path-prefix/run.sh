#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -DCMAKE_INSTALL_PREFIX=/ -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "qt-path-prefix OK" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -DCMAKE_INSTALL_PREFIX=/ -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a -q "qt-path-prefix OK" "$T/conf2.log" || { cat "$T/conf2.log"; exit 1; }
echo "qt-path-prefix OK"
