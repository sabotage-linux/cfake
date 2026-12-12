cmake_minimum_required(VERSION 3.16)
project(scriptcopydir LANGUAGES CXX)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/done.txt"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/srcdir" "${CMAKE_CURRENT_BINARY_DIR}/outdir"
  COMMAND ${CMAKE_COMMAND} -E touch "${CMAKE_CURRENT_BINARY_DIR}/done.txt"
  VERBATIM)
add_custom_target(gen_out ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/done.txt")
