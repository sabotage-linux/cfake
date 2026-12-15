#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
CXX="ccache g++" CC="ccache gcc" "$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
cat "$D/conf.log"
grep -q "CXXARG1=\[ g++\]" "$D/conf.log" || { echo "missing CXX ARG1"; exit 1; }
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
echo PASS
