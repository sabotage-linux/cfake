#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "IPA test ARGC=\[9\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "IPA pollcfg res=\[OFF\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "IPA rpathcfg res=\[OFF\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "if-paren-args OK"
