#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")" -B "$D/b" -DCFAKE_FIND_BASIC=ON > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -a "WB_HAS_WRAP_ZLIB yes" "$D/conf.log" >/dev/null || { cat "$D/conf.log"; exit 1; }
grep -a "WB_HAS_ZLIB yes" "$D/conf.log" >/dev/null || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
echo PASS
