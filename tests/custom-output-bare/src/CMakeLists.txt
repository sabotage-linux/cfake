cmake_minimum_required(VERSION 3.5)
project(bareout C)
add_custom_command(OUTPUT something_that_never_exists
  COMMAND ${CMAKE_COMMAND} -E touch something_that_never_exists)
add_custom_target(GenStamp DEPENDS something_that_never_exists)
add_executable(prog main.c)
add_dependencies(prog GenStamp)
