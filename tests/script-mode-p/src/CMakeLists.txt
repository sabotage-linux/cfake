cmake_minimum_required(VERSION 3.10)
project(t LANGUAGES C)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/out.txt" "${CMAKE_CURRENT_BINARY_DIR}/gen.c"
  COMMAND "${CMAKE_COMMAND}" -DINPUT=${CMAKE_CURRENT_SOURCE_DIR}/in.txt -DOUTPUT=${CMAKE_CURRENT_BINARY_DIR}/out.txt -DOUTPUT_C=${CMAKE_CURRENT_BINARY_DIR}/gen.c -DINPUT_C=${CMAKE_CURRENT_SOURCE_DIR}/gen.c.in -P "${CMAKE_CURRENT_SOURCE_DIR}/gen.cmake"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/in.txt" "${CMAKE_CURRENT_SOURCE_DIR}/gen.cmake" VERBATIM)
add_custom_target(gen_tgt ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/out.txt")
add_executable(t main.c "${CMAKE_CURRENT_BINARY_DIR}/gen.c")
add_dependencies(t gen_tgt)
