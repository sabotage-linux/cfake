#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b1" "$T/b2"
out=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b1" 2>&1)
echo "$out" | grep -q "CID=\[GNU\]" || { echo "FAIL detect GNU" >&2; echo "$out" >&2; exit 1; }
out2=$("$REPL" -S "$(dirname "$0")/src" -B "$T/b2" -DCMAKE_C_COMPILER_ID=CPROC -DCMAKE_C_COMPILER_SIMULATE_ID=GNU -DCMAKE_CXX_COMPILER_ID=CPROC -DCMAKE_CXX_COMPILER_SIMULATE_ID=GNU 2>&1)
echo "$out2" | grep -q "CID=\[CPROC\].*SIM=\[GNU\]" || { echo "FAIL simulate override" >&2; echo "$out2" >&2; exit 1; }
make -C "$T/b2" -s -j2 >/dev/null
"$T/b2/compid"
echo "compiler-id tests OK ($T)"
