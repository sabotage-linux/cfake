cmake_minimum_required(VERSION 3.16)
project(genexfilter LANGUAGES CXX)
add_library(Qt6Qml STATIC qml.cpp)
file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/qt6qml_metatypes.json" CONTENT "{}")
target_sources(Qt6Qml PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/qt6qml_metatypes.json")
set(genex_list "$<REMOVE_DUPLICATES:$<FILTER:$<TARGET_PROPERTY:Qt6Qml,SOURCES>,INCLUDE,metatypes.json$>>")
file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/foreign.txt" CONTENT "$<IF:$<BOOL:${genex_list}>,--foreign-types=$<JOIN:${genex_list},$<COMMA>>,\n>")
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/out.txt"
  DEPENDS "$<$<BOOL:${genex_list}>:${genex_list}>"
  COMMAND ${CMAKE_COMMAND} -E touch "${CMAKE_CURRENT_BINARY_DIR}/out.txt"
  VERBATIM)
add_custom_target(genex_out ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/out.txt")
