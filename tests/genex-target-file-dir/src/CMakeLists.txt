cmake_minimum_required(VERSION 3.10)
project(genextargetfiledir C)
add_executable(tool tool.c)
add_custom_target(useit ALL COMMAND ${CMAKE_COMMAND} -E echo "$<TARGET_FILE_DIR:tool>" VERBATIM)
add_custom_command(TARGET tool POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E create_symlink tool "${CMAKE_CURRENT_BINARY_DIR}/tool-link"
  WORKING_DIRECTORY "$<TARGET_FILE_DIR:tool>"
  VERBATIM)
