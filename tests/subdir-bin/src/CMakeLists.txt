cmake_minimum_required(VERSION 3.10)
project(subdirbin LANGUAGES C)
add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/projsub ${CMAKE_BINARY_DIR}/custombin)
add_executable(app main.c)
