#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! pkg-config --exists libcurl 2>/dev/null; then
  if [ -d /root/sabotage-root/lib/pkgconfig ]; then
    export PKG_CONFIG_LIBDIR=/root/sabotage-root/lib/pkgconfig:/root/sabotage-root/usr/lib/pkgconfig
  fi
fi
pkg-config --exists libcurl 2>/dev/null || { echo "libcurl.pc missing, skip"; exit 0; }
T=$(mktemp -d)
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1
grep -q "LIBENTRY=\[z\]" "$T/conf.log" || grep -q "LIBENTRY=\[curl\]" "$T/conf.log"
if grep -q "LIBENTRY=\[-DWITH_GZFILEOP\]" "$T/conf.log"; then echo "FAIL define leaked into LIBRARIES"; exit 1; fi
if grep -q "LIBENTRY=\[-l" "$T/conf.log"; then echo "FAIL dash-l leaked into LIBRARIES"; exit 1; fi
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "pkg-libs-dashd tests OK ($T)"
