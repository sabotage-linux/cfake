#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "CPU validate OK" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "CPU sort parsed=\[all/HEAD/FALSE\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "cpa-unparsed-shadow OK"
