#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
make -C "$T/b" install DESTDIR="$T/stage" > "$T/inst.log" 2>&1 || { cat "$T/inst.log"; exit 1; }
test -f "$T/stage/usr/local/bin/prog-real" || { echo "no prog-real"; find "$T/stage"; exit 1; }
test -x "$T/stage/usr/local/bin/prog-real" || { echo "prog-real not executable"; exit 1; }
grep -q "exec prog" "$T/stage/usr/local/bin/prog-real" || { echo "wrapper content wrong"; cat "$T/stage/usr/local/bin/prog-real"; exit 1; }
echo "install-code-component OK"
