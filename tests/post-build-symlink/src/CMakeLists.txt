cmake_minimum_required(VERSION 3.5)
project(postbuild C)
add_executable(prog main.c)
add_custom_command(TARGET prog POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E remove -f "prog-link"
  COMMAND ${CMAKE_COMMAND} -E create_symlink "prog" "prog-link"
  WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/prog-link" DESTINATION bin)
