#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1 || true)
echo "$out" | grep -q "string begin index: 10 is out of range 0 - 3" || { echo "FAIL string range" >&2; echo "$out" >&2; exit 1; }
echo "$out" | grep -q "list index: 5 out of range (-2, 1)" || { echo "FAIL list range" >&2; echo "$out" >&2; exit 1; }
echo "$out" | grep -q "divide by zero" || { echo "FAIL math div0" >&2; echo "$out" >&2; exit 1; }
echo "error-text tests OK ($T)"
