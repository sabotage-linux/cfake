#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
# object rules must carry generated deps, both direct and transitive
grep -a "core.cpp.o:" "$T/b/Makefile" | grep -a "gen2.h" > /dev/null || { echo "core obj lacks gen2 direct dep"; grep -a "core.cpp" "$T/b/Makefile" | head -5; exit 1; }
grep -a "core.cpp.o:" "$T/b/Makefile" | grep -a "gen1.h" > /dev/null || { echo "core obj lacks gen1 transitive dep"; grep -a "core.cpp" "$T/b/Makefile" | head -5; exit 1; }
grep -a "main.cpp.o:" "$T/b/Makefile" | grep -a "gen1.h" > /dev/null || { echo "main obj lacks gen1 transitive dep"; grep -a "main.cpp" "$T/b/Makefile" | head -5; exit 1; }
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/app" || { echo "app rc nonzero"; exit 1; }
echo "gen-header-deps OK"
