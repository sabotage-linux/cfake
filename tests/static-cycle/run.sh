#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
line=$(grep -m1 "libA_OUT.*libB_OUT.*libC_OUT.*libA_OUT" "$T/b/Makefile") || { echo "FAIL cycle not repeated twice" >&2; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/app"
echo "static-cycle tests OK ($T)"
