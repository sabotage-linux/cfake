#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "RES=\[" "$T/conf.log"
if grep -q "RES=\[.*NOTFOUND" "$T/conf.log"; then echo "FAIL dash-l NOTFOUND"; exit 1; fi
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "findlib-dashl tests OK ($T)"
