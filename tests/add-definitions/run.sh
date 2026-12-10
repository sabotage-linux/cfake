#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! pkg-config --exists jansson 2>/dev/null; then
  if [ -d /root/sabotage-root/lib/pkgconfig ]; then
    export PKG_CONFIG_LIBDIR=/root/sabotage-root/lib/pkgconfig:/root/sabotage-root/usr/lib/pkgconfig
  fi
fi
pkg-config --exists jansson 2>/dev/null || { echo "jansson.pc missing, skip"; exit 0; }
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" >/dev/null 2>&1
if grep -q -- '-D/' "$T/b/Makefile"; then echo "FAIL slash define leaked"; exit 1; fi
grep -q -- '-DFOO=1' "$T/b/Makefile"
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "add-definitions tests OK ($T)"
