#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "ILP inlist true" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "ILP fn pol=\[QTP0003\] in" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "if-inlist-policy OK"
