#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
# Oracle drops the empty ${EMPTYFLAVOR} expansion in COMMAND, so
# perl sees one arg (hello). Discriminates dropped-vs-kept empty.
test "$(cat "$D/b/out.txt")" = "1" || { echo "argc wrong"; cat "$D/b/out.txt"; echo; exit 1; }
echo PASS
