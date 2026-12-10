#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
mkdir -p "$D/incA"
printf 'x\n' > "$D/incA/my.h"
printf 'x\n' > "$D/incA/libmylib.so"
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -DHINTDIR="$D/incA" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "MYHDR=\[$D/incA\]" "$T/conf.log" || { echo "FAIL MYHDR hint"; cat "$T/conf.log"; exit 1; }
if grep -q "MYLIB=\[.*NOTFOUND" "$T/conf.log"; then echo "FAIL MYLIB hint"; cat "$T/conf.log"; exit 1; fi
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "findpath-hints tests OK ($T)"
