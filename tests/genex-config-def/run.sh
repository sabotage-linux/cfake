#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b" "$T/bd"
env CFLAGS="" CXXFLAGS="" "$REPL" -DCMAKE_BUILD_TYPE=Release -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t" && exit 1 || test $? -eq 3
env CFLAGS="" CXXFLAGS="" "$REPL" -DCMAKE_BUILD_TYPE=Debug -S "$(dirname "$0")/src" -B "$T/bd" >/dev/null 2>&1
make -C "$T/bd" -s -j2 >/dev/null
"$T/bd/t" && exit 1 || test $? -eq 2
echo "genex-config-def tests OK ($T)"
