#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1)
echo "$out" | grep -q "HAVE_UINT64_T=\[1\]" || { echo "FAIL type-exists list split" >&2; echo "$out" >&2; exit 1; }
echo "type-exists tests OK ($T)"
