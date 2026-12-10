#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
command -v ccache >/dev/null 2>&1 || { echo "SKIP no ccache"; exit 0; }
T=$(mktemp -d)
mkdir -p "$T/b"
export CC="ccache gcc" CXX="ccache g++"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1)
echo "$out" | grep -q "CVER=\[.*\]" || { echo "FAIL ccache prefix" >&2; echo "$out" >&2; exit 1; }
echo "$out" | grep -q "CVER=\[\]" && { echo "FAIL empty version" >&2; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/ccprefix"
echo "ccache-prefix tests OK ($T)"
