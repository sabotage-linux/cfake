#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
PATH_SAVE=$PATH
PATH=/usr/bin:/bin
export PATH
if command -v python3 >/dev/null 2>&1; then
  echo "note: python3 present, hash test still must pass without it"
fi
"$REPL" -S "$(dirname "$0")" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/shash" || { echo "binary missing"; exit 1; }
echo PASS
