cmake_minimum_required(VERSION 3.10)
project(tfo CXX)
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
add_executable(gen gen.cpp)
add_custom_command(OUTPUT ${CMAKE_BINARY_DIR}/gen.h
  COMMAND ${CMAKE_COMMAND} -E copy $<TARGET_FILE:gen> ${CMAKE_BINARY_DIR}/gen.h
  DEPENDS gen
  VERBATIM)
add_executable(tfo main.cpp ${CMAKE_BINARY_DIR}/gen.h)
