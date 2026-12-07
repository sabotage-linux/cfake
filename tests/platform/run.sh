#!/bin/sh
# Platform identity tests: target must come from $CC predefined macros,
# host from $HOSTCC, never from uname. Requires: gcc (and mingw if present).
set -eu
REPL=${1:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/src" "$T/b1" "$T/b2" "$T/b3"
cat > "$T/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.10)
project(sysprobe LANGUAGES C)
message(STATUS "SYS=${CMAKE_SYSTEM_NAME}/${CMAKE_SYSTEM_PROCESSOR} cross=${CMAKE_CROSSCOMPILING}")
message(STATUS "HOST=${CMAKE_HOST_SYSTEM_NAME}/${CMAKE_HOST_SYSTEM_PROCESSOR}")
CMAKE
fail() { echo "FAIL: $*" >&2; exit 1; }

echo "[native]"
cd "$T/b1"; out=$("$REPL" ../src 2>&1); echo "$out" | grep -q 'SYS=Linux/x86_64 cross=FALSE' || fail "native target"
echo "$out" | grep -q 'HOST=Linux/x86_64' || fail "native host"
grep -q '^CMAKE_SYSTEM_NAME=Linux$' config.mak || fail "config.mak system name"

echo "[-m32 via CC flags]"
cd "$T/b2"; out=$(CC='gcc -m32' HOSTCC=gcc "$REPL" ../src 2>&1); echo "$out" | grep -q 'SYS=Linux/i386 cross=TRUE' || fail "m32 target: $out"
echo "$out" | grep -q 'HOST=Linux/x86_64' || fail "m32 host"

if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
  echo "[mingw cross]"
  cd "$T/b3"; out=$(CC=x86_64-w64-mingw32-gcc HOSTCC=gcc "$REPL" ../src 2>&1)
  echo "$out" | grep -q 'SYS=Windows/x86_64 cross=TRUE' || fail "mingw target: $out"
  echo "$out" | grep -q 'HOST=Linux/x86_64' || fail "mingw host"
else
  echo "[mingw cross] skipped (no mingw compiler)"
fi
echo "platform tests OK ($T)"
