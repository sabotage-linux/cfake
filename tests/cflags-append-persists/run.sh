#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
env -u CFLAGS -u CXXFLAGS "$REPL" -DCMAKE_C_FLAGS="-DUSERC=1" -DCMAKE_CXX_FLAGS="-DUSERCXX=1" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -a "fPIC" "$D/b/config.mak" >/dev/null || { echo "no -fPIC in config.mak"; cat "$D/b/config.mak" | grep -a "CFLAGS" ; exit 1; }
grep -a "USERC" "$D/b/config.mak" >/dev/null || { echo "lost user CFLAGS"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
"$D/b/cap"
echo PASS
