#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "to_remove=" "$T/conf.log" | head -2
grep -a "after=" "$T/conf.log" | head -3
grep -a "after=\[a.c;b.c\]" "$T/conf.log" >/dev/null || { echo "FAIL after"; cat "$T/conf.log" | tail -10; exit 1; }
grep -a "after2=\[a.c;b.c\]" "$T/conf.log" >/dev/null || { echo "FAIL after2"; exit 1; }
echo "list-remove-item-none OK"
