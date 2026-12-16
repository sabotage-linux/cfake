#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*);; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/app" || { echo "app missing"; exit 1; }
"$D/b/app" || { echo "app rc nonzero"; exit 1; }
if ls "$D"/b/CMakeFiles/app.dir/main.cpp.o >/dev/null 2>&1; then echo "standalone obj compiled despite HEADER_FILE_ONLY"; exit 1; fi
echo PASS
