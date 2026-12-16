cmake_minimum_required(VERSION 3.10)
project(flp C)
# Script-named PATHS must win over a bare -l probe (FindQt4 requires
# a path to derive QT_LIBRARY_DIR from).
find_library(FLP_LIB NAMES m PATHS /lib /lib64 /usr/lib64 /usr/lib NO_DEFAULT_PATH)
message(STATUS "FLP=[${FLP_LIB}]")
if(FLP_LIB STREQUAL "-lm")
  message(FATAL_ERROR "PATHS ignored, got bare -lm")
endif()
if(NOT FLP_LIB MATCHES "libm")
  message(FATAL_ERROR "expected libm path, got ${FLP_LIB}")
endif()
add_executable(flp main.c)
target_link_libraries(flp PRIVATE ${FLP_LIB})
