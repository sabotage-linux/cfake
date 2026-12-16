cmake_minimum_required(VERSION 3.10)
project(cargs CXX)
find_package(Qt4 REQUIRED)
add_custom_command(OUTPUT ${CMAKE_BINARY_DIR}/ui_demo.h
  COMMAND Qt4::uic ARGS -o ${CMAKE_BINARY_DIR}/ui_demo.h ${CMAKE_CURRENT_SOURCE_DIR}/demo.ui
  VERBATIM)
add_custom_target(genui ALL DEPENDS ${CMAKE_BINARY_DIR}/ui_demo.h)
add_executable(cargs main.cpp)
add_dependencies(cargs genui)
