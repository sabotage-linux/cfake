#!/bin/sh
# Two-package export test (host, no chroot needed):
#  A builds libdemofoo + demofoo.pc + a cfake Targets description.
#  B find_package(demofoo) and links it two ways:
#    1. via $PKG_CONFIG (PKG_CONFIG_LIBDIR=<stage>/lib/pkgconfig)
#    2. via plain -ldemofoo (only LDFLAGS -L<stage>/lib)
# The description file must contain no baked prefix path.
set -eu
ROOT=$(mktemp -d)
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
mkdir -p "$ROOT/A/src" "$ROOT/A/build" "$ROOT/B/src" "$ROOT/B/build"
cat > "$ROOT/A/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.0)
project(demofoo VERSION 1.0 LANGUAGES C)
include(GNUInstallDirs)
add_library(demofoo SHARED foo.c)
target_include_directories(demofoo PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
set_target_properties(demofoo PROPERTIES VERSION 1.0 SOVERSION 1)
install(TARGETS demofoo EXPORT demofooTargets LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR} ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR})
install(FILES foo.h DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
configure_file(demofoo.pc.in demofoo.pc @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/demofoo.pc DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig)
install(EXPORT demofooTargets DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/demofoo)
CMAKE
printf 'int demofoo(void){return 42;}\n' > "$ROOT/A/src/foo.c"
printf 'int demofoo(void);\n' > "$ROOT/A/src/foo.h"
cat > "$ROOT/A/src/demofoo.pc.in" <<'PC'
prefix=@CMAKE_INSTALL_PREFIX@
libdir=${prefix}/lib
includedir=${prefix}/include

Name: demofoo
Description: demo foo
Version: @CMAKE_PROJECT_VERSION@
Libs: -L${libdir} -ldemofoo
Cflags: -I${includedir}
PC
cat > "$ROOT/B/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.0)
project(usesdemo LANGUAGES C)
find_package(demofoo REQUIRED)
add_executable(usesdemo main.c)
target_link_libraries(usesdemo demofoo)
CMAKE
printf '#include <stdio.h>\nint demofoo(void);\nint main(void){printf("demofoo=%%d\\n", demofoo()); return demofoo()==42?0:1;}\n' > "$ROOT/B/src/main.c"

cd "$ROOT/A/build"
"$REPL" -DCMAKE_INSTALL_PREFIX="$ROOT/stageA" ../src >/dev/null
make -s -j4
make -s install
test -f "$ROOT/stageA/lib/pkgconfig/demofoo.pc"
TARGETS=$(echo "$ROOT"/stageA/lib/cmake/demofoo/*Targets.cmake)
test -f "$TARGETS"
grep -q 'add_library(demofoo' "$TARGETS"
if grep -q "IMPORTED_LOCATION" "$TARGETS"; then echo "FAIL: baked IMPORTED_LOCATION" >&2; exit 1; fi
if grep -q "$ROOT/A" "$TARGETS"; then echo "FAIL: build path baked into description" >&2; exit 1; fi

cd "$ROOT/B/build"
PKG_CONFIG_LIBDIR="$ROOT/stageA/lib/pkgconfig" "$REPL" -DCMAKE_PREFIX_PATH="$ROOT/stageA" ../src >/dev/null 2>&1
grep -q "$ROOT/stageA/lib" Makefile || { echo "FAIL: pkg-config -L missing from link line" >&2; exit 1; }
make -s -j4
LD_LIBRARY_PATH="$ROOT/stageA/lib" ./usesdemo | grep -q 'demofoo=42'
echo "pkg-config path OK"

rm -f Makefile config.mak
LDFLAGS="-L$ROOT/stageA/lib" "$REPL" -DCMAKE_PREFIX_PATH="$ROOT/stageA" ../src >/dev/null 2>&1
grep -q -- '-ldemofoo' Makefile || { echo "FAIL: -l fallback missing" >&2; exit 1; }
make -s -j4
LD_LIBRARY_PATH="$ROOT/stageA/lib" ./usesdemo | grep -q 'demofoo=42'
echo "-l fallback OK"
echo "demo-export test OK ($ROOT)"
