#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "NAMEWE" "$T/conf.log" | head -10
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/namewe" || { echo "app rc nonzero"; exit 1; }
echo "name-we OK"
