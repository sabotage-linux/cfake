cmake_minimum_required(VERSION 3.5)
project(cea C)
set(EMPTYFLAVOR "")
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/out.txt
  COMMAND perl -e "print scalar(@ARGV)" ${EMPTYFLAVOR} "hello" > ${CMAKE_CURRENT_BINARY_DIR}/out.txt
  DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/in.txt VERBATIM)
add_custom_target(gen ALL DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/out.txt)
add_executable(cea main.c)
