#!/bin/sh
set -eu
if ! command -v qmake4 >/dev/null 2>&1 && [ ! -x /bin/qmake4 ] && [ ! -x /opt/qt4/bin/qmake4 ]; then echo "SKIP no qmake4 on this host"; exit 0; fi
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*);; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
if grep -a "ARGS" "$D/b/Makefile" >/dev/null; then echo "ARGS leaked into recipe"; grep -a "ARGS" "$D/b/Makefile" | head -3; exit 1; fi
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/cargs" || { echo "binary missing"; exit 1; }
echo PASS
