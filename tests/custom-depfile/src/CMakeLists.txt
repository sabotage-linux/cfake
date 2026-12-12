cmake_minimum_required(VERSION 3.16)
project(customdepfile LANGUAGES CXX)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/out.txt"
  COMMAND ${CMAKE_COMMAND} -E touch "${CMAKE_CURRENT_BINARY_DIR}/out.txt"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/in.txt"
  DEPFILE "${CMAKE_CURRENT_BINARY_DIR}/out.txt.d"
  VERBATIM)
add_custom_target(gen_out ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/out.txt")
