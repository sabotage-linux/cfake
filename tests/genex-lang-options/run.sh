#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 V=1 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
if grep -a "lib.c.o" "$T/build.log" | grep -a -q -- "-Wconversion-null"; then echo "C object carries CXX-only flag"; cat "$T/build.log"; exit 1; fi
echo "genex-lang-options OK"
