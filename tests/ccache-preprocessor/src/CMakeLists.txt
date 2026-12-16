cmake_minimum_required(VERSION 3.20)
project(ccpreproc CXX)
# Oracle split: COMPILER is the first word, ARG1 the rest.
# Compile lines use the full tc string, so builds work. A perl
# preprocessor string built from COMPILER alone ("ccache" -E)
# fails inside ccache; oracle has the same flaw with WebKit.
# This test pins the split + ARG1 reconstruction and a working
# preprocessor invocation built from both halves.
message(STATUS "CXXFULL=[${CMAKE_CXX_COMPILER}] ARG1=[${CMAKE_CXX_COMPILER_ARG1}]")
if(NOT CMAKE_CXX_COMPILER MATCHES "ccache")
  message(FATAL_ERROR "CXX=[${CMAKE_CXX_COMPILER}] lacks launcher word")
endif()
if(NOT CMAKE_CXX_COMPILER_ARG1 MATCHES "g\\+\\+")
  message(FATAL_ERROR "ARG1=[${CMAKE_CXX_COMPILER_ARG1}] lacks real compiler")
endif()
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/probe.h" "#define GEN_OK 42\nint gen_value = GEN_OK;\n")
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/probe.pp"
  COMMAND sh -c "exec ${CMAKE_CXX_COMPILER}${CMAKE_CXX_COMPILER_ARG1} -E -x c++ ${CMAKE_CURRENT_BINARY_DIR}/probe.h > ${CMAKE_CURRENT_BINARY_DIR}/probe.pp"
  DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/probe.h" VERBATIM)
add_custom_target(genpp ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/probe.pp")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int main(void){return 0;}\n")
add_executable(ccpreproc main.cpp)
add_dependencies(ccpreproc genpp)
