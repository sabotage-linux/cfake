#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if [ ! -d /cfake ] && [ ! -d /src ]; then echo "pkg-imported-version OK (skipped on host)"; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "PIV found=\[TRUE\]\|PIV found=\[1\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "pkg-imported-version OK"
