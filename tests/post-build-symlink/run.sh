#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -L "$T/b/prog-link" || { echo "no prog-link symlink"; ls -la "$T/b"; exit 1; }
make -C "$T/b" install DESTDIR="$T/stage" > "$T/inst.log" 2>&1 || { cat "$T/inst.log"; exit 1; }
test -L "$T/stage/usr/local/bin/prog-link" || { echo "no staged link"; find "$T/stage" | head -20; exit 1; }
echo "post-build-symlink OK"
