#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
BOOSTINC=${BOOSTINC:-}
if [ -z "$BOOSTINC" ]; then echo "BOOSTINC not set, skip"; exit 0; fi
env CXXFLAGS="-I$BOOSTINC" "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "boost_system" "$T/conf.log" || grep -q "boost_program_options" "$T/conf.log" || { echo "FAIL no boost libs in log"; cat "$T/conf.log"; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "findboost-components tests OK ($T)"
