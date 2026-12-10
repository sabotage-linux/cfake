cmake_minimum_required(VERSION 3.5)
project(genver C)
add_custom_command(OUTPUT something_that_never_exists
  COMMAND ${CMAKE_COMMAND} -DSOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR} -DOUTPUT_DIR=${CMAKE_CURRENT_BINARY_DIR} -P ${CMAKE_CURRENT_SOURCE_DIR}/git-version.cmake)
add_custom_target(GitVersion DEPENDS something_that_never_exists)
add_executable(prog main.c)
add_dependencies(prog GitVersion)
