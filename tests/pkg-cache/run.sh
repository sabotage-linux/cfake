#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
if ! pkg-config --exists zlib 2>/dev/null; then
  if [ -d /root/sabotage-root/lib/pkgconfig ]; then
    export PKG_CONFIG_LIBDIR=/root/sabotage-root/lib/pkgconfig:/root/sabotage-root/usr/lib/pkgconfig
  fi
fi
pkg-config --exists zlib 2>/dev/null || { echo "zlib.pc missing, skip"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
CFAKE_PROFILE=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "pkg-cache OK" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -a "PROFILE pkgmemo" "$T/conf.log" || { echo "no pkgmemo line"; cat "$T/conf.log"; exit 1; }
echo "pkg-cache OK"
