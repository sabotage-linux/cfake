#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! command -v python2 >/dev/null 2>&1 && ! command -v python2.7 >/dev/null 2>&1; then
  echo "SKIP no python2 on PATH"
  exit 0
fi
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
grep -q "MAJOR=\[2\]" "$D/conf.log" || { cat "$D/conf.log"; exit 1; }
echo PASS
