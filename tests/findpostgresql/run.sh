#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "FPG found=" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
if grep -q "FPG found=\[TRUE\]" "$T/conf.log"; then
  grep -q "FPG has-target" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
fi
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "findpostgresql OK"
