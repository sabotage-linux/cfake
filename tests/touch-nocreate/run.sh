#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*);; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -q "test -f" "$D/b/Makefile" || { echo "missing touch_nocreate emit"; exit 1; }
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test ! -e "$D/b/missing_file_xyz" || { echo "touch_nocreate created missing file"; exit 1; }
test -x "$D/b/tn" || { echo "binary missing"; exit 1; }
echo PASS
