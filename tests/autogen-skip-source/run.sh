#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -q "qrc_on.cpp" "$D/b/Makefile" || { echo "missing active qrc rule"; exit 1; }
if grep -q "qrc_skip.cpp" "$D/b/Makefile"; then echo "SKIP_AUTOGEN qrc still compiled"; exit 1; fi
if grep -q "qrc_ownskip.cpp" "$D/b/Makefile"; then echo "SKIP_AUTORCC qrc still compiled"; exit 1; fi
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/app" || { echo "binary missing"; exit 1; }
echo PASS
