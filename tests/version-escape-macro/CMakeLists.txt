cmake_minimum_required(VERSION 3.5)
project(vem C)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/out.txt
  COMMAND ${CMAKE_COMMAND} -DINPUT=${CMAKE_CURRENT_SOURCE_DIR}/in.txt -DOUTPUT=${CMAKE_CURRENT_BINARY_DIR}/out.txt
    '-DVERSION_SOURCES=VERSION;${CMAKE_CURRENT_SOURCE_DIR}/VERSION;LICENSE;${CMAKE_CURRENT_SOURCE_DIR}/LICENSE'
    -DGIT_DIR= -DGIT_COMMAND= '' -P ${CMAKE_CURRENT_SOURCE_DIR}/vs.cmake)
add_custom_target(gen DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/out.txt)
add_executable(vem main.c)
add_dependencies(vem gen)
