cmake_minimum_required(VERSION 3.10)
project(tn C)
add_executable(tn main.c)
add_custom_command(TARGET tn POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E touch_nocreate ${CMAKE_BINARY_DIR}/tn
  COMMAND ${CMAKE_COMMAND} -E touch_nocreate ${CMAKE_BINARY_DIR}/missing_file_xyz
  VERBATIM)
