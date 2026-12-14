#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
CFAKE_VERBOSE=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
if grep -a -q -- " -l -O0" "$T/conf.log"; then echo "bare -l in probe line"; grep -a "\[probe\]" "$T/conf.log"; exit 1; fi
echo "probe-empty-libarg OK"
