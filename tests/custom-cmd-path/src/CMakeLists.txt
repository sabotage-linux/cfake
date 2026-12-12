cmake_minimum_required(VERSION 3.16)
project(customcmdpath LANGUAGES CXX)
add_executable(mytool main.cpp)
add_subdirectory(sub)
