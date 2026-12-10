cmake_minimum_required(VERSION 3.10)
project(compid LANGUAGES C CXX)
message(STATUS "CID=[${CMAKE_C_COMPILER_ID}] CXXID=[${CMAKE_CXX_COMPILER_ID}] SIM=[${CMAKE_C_COMPILER_SIMULATE_ID}]")
add_executable(compid main.c)
