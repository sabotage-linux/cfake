#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! pkg-config --exists xcb 2>/dev/null; then
  if [ -d /root/sabotage-root/lib/pkgconfig ]; then
    export PKG_CONFIG_LIBDIR=/root/sabotage-root/lib/pkgconfig:/root/sabotage-root/usr/lib/pkgconfig
  fi
fi
pkg-config --exists xcb 2>/dev/null || { echo "xcb.pc missing, skip"; exit 0; }
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "pkg-version-constraint tests OK ($T)"
