#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SRC=$(cd "$(dirname "$0")/src" && pwd)
# No env build flags -> empty build type, matching CMake; no config flags.
mkdir -p "$T/b"
env -u CFLAGS -u CXXFLAGS -u LDFLAGS "$REPL" -S "$SRC" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "^CMAKE_BUILD_TYPE=$" "$T/b/config.mak" || { echo "FAIL no-env build type not empty"; cat "$T/b/config.mak"; exit 1; }
if grep -a -q -E -- "CMAKE_BUILD_TYPE=(Custom|Release|Debug)" "$T/b/config.mak" || grep -a -q -- "-DNDEBUG" "$T/b/Makefile"; then echo "FAIL no-env got a build type/config flags"; exit 1; fi
# Env build flags -> Custom, optimized from env flags and no Release defaults added.
mkdir -p "$T/bc"
env CFLAGS="-O1 -DCUSTOM_TEST" CXXFLAGS="" LDFLAGS="" "$REPL" -S "$SRC" -B "$T/bc" > "$T/confc.log" 2>&1 || { cat "$T/confc.log"; exit 1; }
grep -a -q "CMAKE_BUILD_TYPE=Custom" "$T/bc/config.mak" || { echo "FAIL env flags default not Custom"; cat "$T/bc/config.mak"; exit 1; }
make -C "$T/bc" -s -j2 > "$T/makec.log" 2>&1 || { cat "$T/makec.log"; exit 1; }
grep -a -q -- "-O1 -DCUSTOM_TEST" "$T/bc/config.mak" || { echo "FAIL Custom lost env CFLAGS"; grep -a "^CFLAGS=" "$T/bc/config.mak"; exit 1; }
if grep -a -q -- "-DNDEBUG" "$T/bc/Makefile"; then echo "FAIL Custom got Release flags"; exit 1; fi
# Project default branch sees the empty value and sets Release itself.
mkdir -p "$T/bp"
env CFLAGS="-O2" CXXFLAGS="" LDFLAGS="" "$REPL" -S "$(dirname "$0")/proj" -B "$T/bp" > "$T/confp.log" 2>&1 || { cat "$T/confp.log"; exit 1; }
grep -a -q "CMAKE_BUILD_TYPE=Release" "$T/bp/config.mak" || { echo "FAIL project default not Release"; cat "$T/bp/config.mak"; exit 1; }
grep -a -q -- "-DNDEBUG" "$T/bp/Makefile" || { echo "FAIL project-default Release lacks -DNDEBUG"; exit 1; }
echo "build-type-default OK"
