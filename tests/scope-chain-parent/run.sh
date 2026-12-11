#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "SCPP wrap outer=\[inner-val\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCPP sub after subval=\[sub-val\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCPP top2 subval=\[sub-val\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "scope-chain-parent OK"
