#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b" "$T/br"
# Oracle seeds CMAKE_BUILD_TYPE empty (DEFINED true, value empty), so
# if(NOT CMAKE_BUILD_TYPE) fires and the script sets Release itself.
env CFLAGS="" CXXFLAGS="" "$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
ls "$T/b"/cfg_Release.txt >/dev/null
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t" || test $? -eq 3
env CFLAGS="" CXXFLAGS="" "$REPL" -DCMAKE_BUILD_TYPE=Release -S "$(dirname "$0")/src" -B "$T/br" >/dev/null 2>&1
ls "$T/br"/cfg_Release.txt >/dev/null
make -C "$T/br" -s -j2 >/dev/null
"$T/br/t" || test $? -eq 3
echo "config-empty tests OK ($T)"
