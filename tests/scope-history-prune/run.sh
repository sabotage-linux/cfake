#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
( ulimit -v 262144; "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 ) || { cat "$T/conf.log"; exit 1; }
grep -qx "800000" "$T/b/biglen.txt" || { cat "$T/conf.log"; exit 1; }
grep -qx "innermost x=outer-x y=root-y" "$T/b/snap.txt" || { cat "$T/b/snap.txt"; exit 1; }
grep -qx "inner-after x=outer-x" "$T/b/snap.txt" || { cat "$T/b/snap.txt"; exit 1; }
grep -qx "outer-after x=inner-parent-x y=inner-parent-y" "$T/b/snap.txt" || { cat "$T/b/snap.txt"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "scope-history-prune OK"
