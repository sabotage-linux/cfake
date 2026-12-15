#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! command -v nasm >/dev/null 2>&1; then echo "skip: no nasm"; exit 0; fi
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/anuse" || { echo "binary missing"; exit 1; }
"$D/b/anuse" || { echo "run failed"; exit 1; }
echo PASS
