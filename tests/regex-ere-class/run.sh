#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "REC path-branch m1=\[/usr/bin/\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "REC slash-branch" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "REC backslash-branch" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "REC q-branch" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "REC replace=\[SLASHrest\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "regex-ere-class OK"
