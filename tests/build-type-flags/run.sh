#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# Release must add -DNDEBUG even when CFLAGS is empty (TESTBUILD case).
env CFLAGS="" CXXFLAGS="" "$REPL" -DCMAKE_BUILD_TYPE=Release -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q -- "-DNDEBUG" "$T/b/Makefile" || { echo "FAIL Release lacks -DNDEBUG in Makefile"; grep -a -m1 "main.c" "$T/b/Makefile" | cut -c1-400; exit 1; }
make -C "$T/b" -s -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
out=$("$T/b/btflags")
echo "Release out: $out"
[ "$out" = "NDEBUG" ] || { echo "FAIL Release binary lacks NDEBUG (got $out)"; exit 1; }
# Debug must not define NDEBUG.
env CFLAGS="" CXXFLAGS="" "$REPL" -DCMAKE_BUILD_TYPE=Debug -S "$(dirname "$0")/src" -B "$T/bd" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/bd" -s -j2 > "$T/make2.log" 2>&1 || { cat "$T/make2.log"; exit 1; }
out2=$("$T/bd/btflags")
echo "Debug out: $out2"
[ "$out2" = "ASSERT_ON" ] || { echo "FAIL Debug binary has NDEBUG (got $out2)"; exit 1; }
echo "build-type-flags PASS"
