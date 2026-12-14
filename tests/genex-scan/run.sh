#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -DCMAKE_BUILD_TYPE=Release -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "GSC o1=\[pre-Release-post\]" "$T/conf.log" || { echo "o1 mismatch"; cat "$T/conf.log"; exit 1; }
grep -q "o2=\[yes\]" "$T/conf.log" || { echo "o2 mismatch"; cat "$T/conf.log"; exit 1; }
grep -q "GSC" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "o4=\[-Werror>literal\]" "$T/conf.log" || { echo "o4 mismatch"; cat "$T/conf.log"; exit 1; }
grep -q "o4=" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "genex-scan OK"
