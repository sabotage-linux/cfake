#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
mkdir -p "$T/src" "$T/b"
cat > "$T/src/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.10)
project(knobtest LANGUAGES C)
option(KNOB_ALPHA "Alpha feature" ON)
option(KNOB_BETA "Beta feature" OFF)
cmake_dependent_option(KNOB_GAMMA "Gamma needs alpha" ON "KNOB_ALPHA" OFF)
set(KNOB_DIR "/opt/knob" CACHE PATH "Knob directory")
set(KNOB_ENUM "one" CACHE STRING "Enum knob")
set_property(CACHE KNOB_ENUM PROPERTY STRINGS "one" "two")
add_library(knobtest STATIC x.c)
CMAKE
printf 'int knobtest(void){return 0;}\n' > "$T/src/x.c"
cd "$T/b"
out=$("$REPL" --list-vars ../src 2>/dev/null)
for want in KNOB_ALPHA KNOB_BETA KNOB_GAMMA KNOB_DIR KNOB_ENUM CMAKE_SYSTEM_NAME; do
  echo "$out" | grep -q "^$want	" || { echo "FAIL missing $want" >&2; exit 1; }
done
echo "$out" | grep KNOB_ALPHA | grep -q 'BOOL' || { echo "FAIL alpha" >&2; exit 1; }
echo "$out" | grep KNOB_GAMMA | grep -q 'if: KNOB_ALPHA' || { echo "FAIL gamma" >&2; exit 1; }
echo "$out" | grep KNOB_DIR | grep -q '/opt/knob' || { echo "FAIL dir" >&2; exit 1; }
echo "$out" | grep KNOB_ENUM | grep -q 'one of: one, two' || { echo "FAIL enum one-of" >&2; exit 1; }
test ! -e Makefile && test ! -e config.mak || { echo "FAIL wrote build files" >&2; exit 1; }
out2=$("$REPL" --list-vars -DKNOB_ALPHA=OFF -DKNOB_EXTRA=hello ../src 2>/dev/null)
echo "$out2" | grep KNOB_ALPHA | grep -q 'OFF' || { echo "FAIL -D override" >&2; exit 1; }
echo "$out2" | grep KNOB_EXTRA | grep -q 'hello' || { echo "FAIL -D-only" >&2; exit 1; }
echo "$out" | grep CMAKE_BUILD_TYPE | grep -q 'one of: Debug, Release, MinSizeRel, RelWithDebInfo' || { echo "FAIL build-type one-of" >&2; exit 1; }
echo "$out" | grep KNOB_ALPHA | grep -q 'one of: ON, OFF' || { echo "FAIL bool one-of" >&2; exit 1; }
echo "list-vars tests OK ($T)"
