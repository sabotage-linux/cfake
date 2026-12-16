#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "INCS=" "$T/conf.log" | head -2
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log" | tail -15 | cut -c1-600; exit 1; }
"$T/b/tiprop" || { echo "app rc nonzero"; exit 1; }
echo "target-include-prop OK"
