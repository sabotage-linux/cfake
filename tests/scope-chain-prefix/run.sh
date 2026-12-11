#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "SCP fn prefix=\[/nowhere/build/lib/cmake\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCP sub prefix=\[/nowhere/build/lib/cmake\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "SCP after marker=\[fn-parent\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "scope-chain-prefix OK"
