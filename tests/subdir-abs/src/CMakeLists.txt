cmake_minimum_required(VERSION 3.5)
project(sabs C)
add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/sub flat)
add_executable(sabs main.c)
