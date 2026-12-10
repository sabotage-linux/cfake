#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
pkg-config --exists xcb || { echo "xcb.pc missing, skip"; exit 0; }
T=$(mktemp -d); mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
make -C "$T/b" -s -j2 >/dev/null
"$T/b/pkgtest"
echo "pkg-get-variable tests OK ($T)"
