#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "gen.cpp.o:" "$T/b/Makefile" | grep -a "gen.h" > /dev/null || { echo "gen obj lacks co-output gen.h dep"; grep -a "gen.cpp" "$T/b/Makefile" | head -5 | cut -c1-900; exit 1; }
make -C "$T/b" -j4 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/app" || { echo "app rc nonzero"; exit 1; }
echo "cooutput-deps OK"
