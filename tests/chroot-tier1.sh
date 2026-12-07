#!/bin/sh
set -eu
cd /cmake-repl
make clean >/dev/null 2>&1; make -s CC=gcc
run() {
  name=$1; src=$2; shift 2
  work=/tmp/t1-$name; rm -rf "$work"; mkdir -p "$work/build"
  cd "$work/build"
  echo "== $name configure"
  /cmake-repl/cmake-repl "$@" "$src" >/dev/null 2>&1 || { echo "FAIL $name configure"; exit 1; }
  echo "== $name build+install"
  make -s -j4 >/dev/null 2>&1 || { echo "FAIL $name build"; make -j1 2>&1 | tail -5; exit 1; }
  make -s install DESTDIR="$work/stage" >/dev/null 2>&1 || { echo "FAIL $name install"; exit 1; }
  echo "OK $name: $(find "$work/stage" -type f | wc -l) files"
  cd /
}
run libcjson /src/build/libcjson/cJSON-1.7.19 -DENABLE_CJSON_UTILS=ON -DENABLE_CJSON_TEST=OFF -DCMAKE_INSTALL_PREFIX=
run wslay /src/build/libwslay/wslay-release-1.1.1 -DCMAKE_INSTALL_PREFIX= -DWSLAY_SHARED=ON -DWSLAY_STATIC=OFF -DWSLAY_EXAMPLES=OFF -DWSLAY_TESTS=OFF
run libuv /src/build/libuv/libuv-1.51.0 -DCMAKE_INSTALL_PREFIX= -DLIBUV_BUILD_TESTS=OFF -DBUILD_TESTING=OFF
run vulkan /src/build/vulkan-headers/Vulkan-Headers-1.3.295 -DCMAKE_INSTALL_PREFIX=
run mbedtls /src/build/mbedtls/mbedtls-2.16.4 -DENABLE_PROGRAMS=ON -DENABLE_TESTING=OFF -DCMAKE_INSTALL_PREFIX=
run ecm /src/build/extra-cmake-modules/extra-cmake-modules-5.29.0 -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=release
echo "ALL CHROOT TIER1 OK"
