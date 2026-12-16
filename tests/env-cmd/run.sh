#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" envgen > "$T/make.log" 2>&1 || { cat "$T/make.log" | tail -15 | cut -c1-600; exit 1; }
grep -a "hello" "$T/make.log" >/dev/null || { echo "FAIL no hello"; cat "$T/make.log" | tail -12 | cut -c1-600; exit 1; }
echo "env-cmd OK"
