#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
pkg-config --exists xcb-composite 2>/dev/null || { echo "xcb-composite missing, skip"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -qx "composite=TRUE" "$T/b/ok.txt" || { cat "$T/b/ok.txt"; cat "$T/conf.log"; exit 1; }
grep -qx "target yes" "$T/b/sub/sub.txt" || { echo "subdirectory target missing"; cat "$T/b/sub/sub.txt" 2>/dev/null; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "findxcb-components OK"
