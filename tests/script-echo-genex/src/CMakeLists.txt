cmake_minimum_required(VERSION 3.10)
project(scriptecho C)
add_library(lib1 SHARED lib1.c)
add_custom_target(print_path ALL
    COMMAND ${CMAKE_COMMAND} -E echo "###$<TARGET_FILE:lib1>###"
    VERBATIM)
add_dependencies(print_path lib1)
