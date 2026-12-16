cmake_minimum_required(VERSION 3.20)
project(wfsrc C)
# file(WRITE) into the binary tree produces a real compile unit.
# The object rule must depend on the written file as a normal
# prerequisite (not order-only), and the file must exist after
# configure. Neovim writes *.test-include.c units this way.
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gen/sub")
write_file("${CMAKE_CURRENT_BINARY_DIR}/gen/sub/unit.c" "int unitfn(void){return 42;}\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.c" "int unitfn(void);\nint main(void){return unitfn()==42?0:1;}\n")
add_executable(wfsrc main.c "${CMAKE_CURRENT_BINARY_DIR}/gen/sub/unit.c")
