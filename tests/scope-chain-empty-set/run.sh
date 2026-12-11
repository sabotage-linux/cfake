#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "SCE child DEFINED-no" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCE top ordered=\[parent\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCE empty defined ok" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCE unset ok" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "scope-chain-empty-set OK"
