#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/src" "$T/b1" "$T/cons" "$T/b2"
cat > "$T/src/CMakeLists.txt" <<'CMAKEEOF'
cmake_minimum_required(VERSION 3.5)
project(foo C)
add_library(foo STATIC foo.c)
install(TARGETS foo EXPORT fooTargets DESTINATION lib)
install(EXPORT fooTargets FILE fooTargets.cmake NAMESPACE Foo:: DESTINATION share/cmake/Foo)
CMAKEEOF
printf 'int foo(void){return 1;}\n' > "$T/src/foo.c"
"$REPL" -S "$T/src" -B "$T/b1" -DCMAKE_INSTALL_PREFIX="$T/prefix" > "$T/c1.log" 2>&1 || { cat "$T/c1.log"; exit 1; }
make -C "$T/b1" install > "$T/i1.log" 2>&1 || { cat "$T/i1.log"; exit 1; }
test -f "$T/prefix/share/cmake/Foo/fooTargets.cmake" || { echo "export file missing"; ls -R "$T/prefix" | head -n 30; exit 1; }
cat > "$T/prefix/share/cmake/Foo/FooConfig.cmake" <<'CFGEOF'
include("${CMAKE_CURRENT_LIST_DIR}/fooTargets.cmake")
CFGEOF
cat > "$T/cons/CMakeLists.txt" <<'CMAKEEOF'
cmake_minimum_required(VERSION 3.5)
project(usefoo C)
find_package(Foo REQUIRED)
add_executable(usefoo main.c)
target_link_libraries(usefoo PRIVATE Foo::foo)
CMAKEEOF
printf 'extern int foo(void); int main(void){return foo()==1?0:1;}\n' > "$T/cons/main.c"
"$REPL" -S "$T/cons" -B "$T/b2" -DCMAKE_PREFIX_PATH="$T/prefix" > "$T/c2.log" 2>&1 || { cat "$T/c2.log"; exit 1; }
make -C "$T/b2" -j4 > "$T/m2.log" 2>&1 || { cat "$T/m2.log"; exit 1; }
test -x "$T/b2/usefoo" || { echo "binary missing"; exit 1; }
echo PASS
