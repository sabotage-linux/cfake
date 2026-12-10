#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
export CFLAGS="-O2"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1)
echo "$out" | grep -q "HAVE_MALLOC=\[1\]" || { echo "FAIL malloc probe" >&2; echo "$out" >&2; exit 1; }
echo "$out" | grep -q "HAVE_CLONEFILE=\[\]" || { echo "FAIL clonefile phantom hit" >&2; echo "$out" >&2; exit 1; }
echo "fnprobe tests OK ($T)"
