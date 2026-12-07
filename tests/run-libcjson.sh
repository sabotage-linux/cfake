#!/bin/sh
# Oracle test in chroot: libcjson via cmake-repl vs real cmake build tree.
# Run inside enter-chroot. Expects sources at /src/build/libcjson/cJSON-1.7.19
set -e
SRC=/src/build/libcjson/cJSON-1.7.19
WORK=$(mktemp -d)
mkdir -p "$WORK/build" "$WORK/src"
cp -a "$SRC"/. "$WORK/src/"
rm -rf "$WORK/src/build"
cd "$WORK/build"
/src/cmake-repl/cmake-repl -DENABLE_CJSON_UTILS=ON -DENABLE_CJSON_TEST=OFF -DCMAKE_INSTALL_PREFIX= "$WORK/src"
make -j4
make install DESTDIR="$WORK/dest"
test -f "$WORK/dest/lib/libcjson.so.1.7.19"
test -f "$WORK/dest/lib/pkgconfig/libcjson.pc"
test -f "$WORK/dest/include/cjson/cJSON.h"
echo "libcjson cmake-repl install OK: $WORK"
