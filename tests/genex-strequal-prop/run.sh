#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
rm -f "$T/b/a.txt" "$T/b/b.txt" "$T/b/c.txt" "$T/b/d.txt" "$T/b/e.txt"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1 || true
for f in a b c d e; do echo "$f=[$(cat "$T/b/$f.txt" 2>/dev/null)]"; done
[ "$(cat "$T/b/a.txt")" = "0" ] || { echo "a want 0"; exit 1; }
[ "$(cat "$T/b/b.txt")" = "1" ] || { echo "b want 1"; exit 1; }
[ "$(cat "$T/b/c.txt")" = "0" ] || { echo "c want 0"; exit 1; }
[ "$(cat "$T/b/d.txt")" = "0" ] || { echo "d want 0"; exit 1; }
[ "$(cat "$T/b/e.txt")" = "1" ] || { echo "e want 1"; exit 1; }
CFAKE_TRANSPILE=0 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
[ "$(cat "$T/b2/b.txt")" = "1" ] || { echo "interp b wrong"; exit 1; }
echo "genex-strequal-prop OK"
