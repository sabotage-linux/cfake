#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "FLE legacy m=\[Core\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "FLE legacy m=\[Gui\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
if grep -q "FLE legacy m=\[\]" "$T/conf.log"; then exit 1; fi
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "foreach-leading-empty OK"
