#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
test -f "$T/b/out/hello.txt" || { ls -R "$T/b" | head -30; cat "$T/conf.log"; exit 1; }
test -f "$T/b/sub/out2/footxt" || { ls -R "$T/b" | head -30; exit 1; }
echo "file-copy-relative OK"
