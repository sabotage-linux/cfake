#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/stage"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" install DESTDIR="$T/stage" > "$T/inst.log" 2>&1 || { cat "$T/inst.log"; exit 1; }
test -f "$T/stage/usr/local/include/sub/a.h" || { echo "FAIL missing installed header"; find "$T/stage"; exit 1; }
echo "install-dir-colon OK"
