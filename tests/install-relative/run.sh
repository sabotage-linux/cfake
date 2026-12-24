#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
SRC=$(cd "$(dirname "$0")" && pwd)
"$REPL" -S "$SRC" -B "$D/b" >/dev/null 2>&1 || { echo "cfake configure failed"; exit 1; }
make -C "$D/b" -j4 >/tmp/ir-make.log 2>&1 || { echo "make failed"; cat /tmp/ir-make.log; exit 1; }
test -f "$D/b/rundir/lib/libirt.a" || { echo "rundir lib missing"; ls -R "$D/b" | head -n 40; exit 1; }
test -f "$D/b/libirt.a" || { echo "build lib missing"; exit 1; }
echo PASS
