#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
grep -q "fake-moc" "$T/b/Makefile"
make -C "$T/b" -s -j2 >/dev/null
"$T/b/automoc-test"
echo "automoc-moc tests OK ($T)"
