#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "binout/myexe" "$T/b/Makefile" || { echo "no binout myexe in Makefile"; exit 1; }
grep -a -q "libout/libmylib.a" "$T/b/Makefile" || { echo "no libout mylib in Makefile"; exit 1; }
grep -a -q "customlib/libsublib.a" "$T/b/Makefile" || { echo "no customlib sublib in Makefile"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/binout/myexe" || { echo "missing binout/myexe"; exit 1; }
test -f "$T/b/libout/libmylib.a" || { echo "missing libout/libmylib.a"; exit 1; }
test -f "$T/b/customlib/libsublib.a" || { echo "missing customlib/libsublib.a"; exit 1; }
"$T/b/binout/myexe" || { echo "myexe run fail"; exit 1; }
"$T/b/binout/subexe" || { echo "subexe run fail"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
make -C "$T/b2" -j4 > "$T/build2.log" 2>&1 || { cat "$T/build2.log"; exit 1; }
test -f "$T/b2/binout/myexe" || { echo "missing interp binout/myexe"; exit 1; }
echo "output-dir OK"
