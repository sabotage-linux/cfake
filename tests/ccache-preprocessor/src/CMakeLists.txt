cmake_minimum_required(VERSION 3.20)
project(ccpreproc CXX)
# WebKit shape: perl preprocessor.pm runs shellwords($preprocessor)
# where $preprocessor is "\"${CMAKE_CXX_COMPILER}\" -E -x c++".
# shellwords splits on whitespace respecting the quotes, so the
# quoted compiler must expand to a word list whose first token is
# the launcher and whose next token is the real compiler:
# CXX="ccache g++" must read back through the variable as two words.
message(STATUS "CXXFULL=[${CMAKE_CXX_COMPILER}] ARG1=[${CMAKE_CXX_COMPILER_ARG1}]")
set(PRE "\"${CMAKE_CXX_COMPILER}\" -E -x c++")
message(STATUS "PRE=[${PRE}]")
if(NOT CMAKE_CXX_COMPILER MATCHES "ccache")
  message(FATAL_ERROR "CXX=[${CMAKE_CXX_COMPILER}] lacks launcher word")
endif()
if(NOT CMAKE_CXX_COMPILER_ARG1 MATCHES "g\\+\\+")
  message(FATAL_ERROR "ARG1=[${CMAKE_CXX_COMPILER_ARG1}] lacks real compiler")
endif()
# Reconstruct what shellwords(PRE) yields: strip outer quotes, split.
string(REPLACE "\"" "" _pre_nq "${PRE}")
string(REPLACE " " ";" _pre_list "${_pre_nq}")
list(GET _pre_list 0 _w0)
list(GET _pre_list 1 _w1)
message(STATUS "WORDS0=[${_w0}] WORDS1=[${_w1}]")
if(NOT _w0 STREQUAL "ccache")
  message(FATAL_ERROR "shellwords word0=[${_w0}] want [ccache]")
endif()
if(NOT _w1 MATCHES "^g")
  message(FATAL_ERROR "shellwords word1=[${_w1}] want [g++]")
endif()
# Probe without quotes-as-one-word: strip the surrounding quotes
# the way shellwords sees them, then split and exec first words.
string(REGEX REPLACE "^\\\"" "" _pre1 "${PRE}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/probe.h" "#define GEN_OK 42\nint gen_value = GEN_OK;\n")
# WebKit/perl runs the preprocessor string through shellwords():
# quotes group, spaces split. Reproduce that split in CMake, then
# exec the word list so "ccache g++" -E reaches ccache then g++.
string(REPLACE "\"" "" _pre_nq2 "${PRE}")
string(REPLACE " " " " _pre_joined "${_pre_nq2}")
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/probe.pp"
  COMMAND sh -c "exec ${_pre_joined} ${CMAKE_CURRENT_BINARY_DIR}/probe.h > ${CMAKE_CURRENT_BINARY_DIR}/probe.pp"
  DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/probe.h" VERBATIM)
add_custom_target(genpp ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/probe.pp")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int main(void){return 0;}\n")
add_executable(ccpreproc main.cpp)
add_dependencies(ccpreproc genpp)
