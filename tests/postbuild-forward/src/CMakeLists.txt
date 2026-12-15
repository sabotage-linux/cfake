cmake_minimum_required(VERSION 3.10)
project(pf CXX)
add_library(gen STATIC gen.cpp)
add_custom_command(TARGET gen POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_CURRENT_SOURCE_DIR}/gen.h ${CMAKE_CURRENT_BINARY_DIR}/fwd_gen.h
  VERBATIM)
add_executable(pf main.cpp)
target_include_directories(pf PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(pf PRIVATE gen)
add_dependencies(pf gen)
set_source_files_properties(main.cpp PROPERTIES OBJECT_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/fwd_gen.h")
