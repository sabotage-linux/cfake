cmake_minimum_required(VERSION 3.5)
project(ccch C)
add_executable(gen gen.c)
add_custom_command(OUTPUT ${CMAKE_CURRENT_BINARY_DIR}/out.txt
  COMMAND ${CMAKE_COMMAND} -E chdir ${CMAKE_CURRENT_SOURCE_DIR} gen ${CMAKE_CURRENT_BINARY_DIR}/out.txt
  DEPENDS gen)
add_executable(useit main.c)
target_include_directories(useit PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_sources(useit PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/out.txt)
set_source_files_properties(${CMAKE_CURRENT_BINARY_DIR}/out.txt PROPERTIES GENERATED TRUE)
