#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "R1=a&amp;b" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R2=a&b&quot;c" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R3=a&b\"c&apos;d" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R4=a&b\"c'd&lt;e" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R5=a&b\"c'd<e&gt;f" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R6=a" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R7=aaa" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R9=yyy" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "R10=yyyd" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "regex-replace-literal OK"
