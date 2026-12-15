cmake_minimum_required(VERSION 3.10)
project(bp C CXX)
add_custom_command(
  OUTPUT ${CMAKE_BINARY_DIR}/gen.h
  BYPRODUCTS ${CMAKE_BINARY_DIR}/gen.cpp
  COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_CURRENT_SOURCE_DIR}/gen.cpp.in ${CMAKE_BINARY_DIR}/gen.cpp
  COMMAND ${CMAKE_COMMAND} -E touch ${CMAKE_BINARY_DIR}/gen.h
  VERBATIM)
add_executable(bp main.cpp ${CMAKE_BINARY_DIR}/gen.cpp)
