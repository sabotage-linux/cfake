cmake_minimum_required(VERSION 3.20)
project(envexp C)
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.c" "int main(void){return 0;}\n")
add_executable(envexp main.c)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/gen.out"
  COMMAND ${CMAKE_COMMAND} -E echo "$ENV{LUA_CPATH}"
  COMMAND ${CMAKE_COMMAND} -E touch "${CMAKE_CURRENT_BINARY_DIR}/gen.out"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/main.c")
add_custom_target(gen ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/gen.out")
