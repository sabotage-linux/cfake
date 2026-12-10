cmake_minimum_required(VERSION 3.10)
project(ccargs LANGUAGES C)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/gen.txt"
  COMMAND make -f ${CMAKE_CURRENT_SOURCE_DIR}/Makefile SOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR} VERBATIM DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/in.txt)
add_custom_target(gen_tgt ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/gen.txt")
add_custom_target(runtgt
  COMMAND python3 -c "import sys; sys.stdout.write('hello')"
  COMMAND echo SECOND WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR} VERBATIM)
add_dependencies(runtgt gen_tgt)
add_executable(ccargs main.c)
add_dependencies(ccargs gen_tgt)
