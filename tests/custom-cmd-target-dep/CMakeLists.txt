cmake_minimum_required(VERSION 3.5)
project(ccd C)
add_executable(gen-gb gen.c)
set_property(TARGET gen-gb PROPERTY RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/genout/")
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/genout/")
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/genout/table.c"
  COMMAND gen-gb "${CMAKE_CURRENT_BINARY_DIR}/genout/table.c")
add_executable(useit use.c "${CMAKE_CURRENT_BINARY_DIR}/genout/table.c")
