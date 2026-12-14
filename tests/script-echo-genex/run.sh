#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
if grep -a -q -- '-E echo' "$T/b/Makefile"; then echo "recipe falls back to cfake -E"; cat "$T/b/Makefile"; exit 1; fi
out=$(make -C "$T/b" print_path 2>&1)
case "$out" in *'###'*'liblib1'*'###'*) ;; *) echo "missing genex path in build output: $out"; exit 1;; esac
echo "script-echo-genex OK"
