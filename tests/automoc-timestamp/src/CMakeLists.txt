cmake_minimum_required(VERSION 3.16)
project(automoc-ts LANGUAGES CXX)
set(CMAKE_AUTOMOC ON)
add_library(myforge STATIC forge.cpp)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/list.txt
  DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/myforge_autogen/timestamp
  COMMAND ${CMAKE_COMMAND} -E touch ${CMAKE_CURRENT_BINARY_DIR}/list.txt
  VERBATIM)
add_custom_target(mlist ALL DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/list.txt)
