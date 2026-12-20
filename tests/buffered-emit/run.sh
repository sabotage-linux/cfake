#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
CFAKE_PROFILE=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "emit-buffer" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
test -s "$T/b/Makefile" || { cat "$T/conf.log"; exit 1; }
test -s "$T/b/config.mak" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
test -x "$T/b/app" || { ls "$T/b" | head -20; cat "$T/make.log"; exit 1; }
grep -q "^install:" "$T/b/Makefile" && { echo "install rule present without install() rules"; exit 1; }
make -C "$T/b" install >/dev/null 2>&1 && { echo "make install must fail without install rules"; exit 1; }
grep -q "^clean:" "$T/b/Makefile" || { echo "no clean rule"; exit 1; }
echo "buffered-emit OK"
