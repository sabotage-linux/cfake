#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cc -shared -fPIC -o "$T/libfake.so" "$HERE/fakelib/fake.c"
mkdir -p "$T/pc"
sed "s|^prefix=.*|prefix=$T|" "$HERE/pc/fakelib.pc" > "$T/pc/fakelib.pc"
sed -i "s|libdir=\${prefix}/lib64|libdir=$T|" "$T/pc/fakelib.pc"
mkdir -p "$T/b"
PKG_CONFIG_PATH="$T/pc" LDFLAGS="-L$T -Wl,-rpath,$T" "$REPL" -S "$HERE/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep "DBG LINK" "$T/conf.log" || true
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
LD_LIBRARY_PATH="$T" "$T/b/t"
echo "genex-link-if OK"
