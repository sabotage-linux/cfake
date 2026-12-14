#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "TAOR hit=111" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "transpile-andor OK"
