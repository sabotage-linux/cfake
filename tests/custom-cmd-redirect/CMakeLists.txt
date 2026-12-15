cmake_minimum_required(VERSION 3.5)
project(ccr C)
add_executable(gen gen.c)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/tokens.h
  COMMAND gen > tokens.h
  DEPENDS gen)
add_executable(useit main.c)
target_include_directories(useit PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_sources(useit PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/tokens.h)
