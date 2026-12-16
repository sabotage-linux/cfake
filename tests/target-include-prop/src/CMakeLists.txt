cmake_minimum_required(VERSION 3.20)
project(tiprop C)
# set_property(TARGET t APPEND PROPERTY INCLUDE_DIRECTORIES dir)
# must add dir to the target compile line (oracle semantics).
# Neovim uses it for LUA_PREFERRED_INCLUDE_DIRS on nvim.
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/inc")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/inc/probe.h" "#define TIP_OK 42\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.c" "#include \"probe.h\"\nint main(void){return TIP_OK==42?0:1;}\n")
add_executable(tiprop main.c)
set_property(TARGET tiprop APPEND PROPERTY INCLUDE_DIRECTORIES "${CMAKE_CURRENT_BINARY_DIR}/inc")
get_target_property(_incs tiprop INCLUDE_DIRECTORIES)
message(STATUS "INCS=[${_incs}]")
