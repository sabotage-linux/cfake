#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
# Flag-carrying compiler: a wrapper-free prefix made of a real flag.
# -Wno-unused-parameter is inert for GCC/Clang and proves word handling.
export CC="gcc -Wno-unused-parameter"
export CXX="g++ -Wno-unused-parameter"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b" 2>&1)
echo "$out" | grep -q "CVER=\[[0-9]" || { echo "FAIL prefixed C version" >&2; echo "$out" >&2; exit 1; }
echo "$out" | grep -q "C_OK=\[1\]" || { echo "FAIL prefixed probe" >&2; echo "$out" >&2; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/cprefix"
echo "compiler-prefix tests OK ($T)"
