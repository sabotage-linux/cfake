cmake_minimum_required(VERSION 3.5)
project(irtest C)
add_library(irt STATIC irt.c)
add_custom_command(TARGET irt POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E env DESTDIR= "${CMAKE_COMMAND}" --install .. --config $<CONFIG> --prefix ${CMAKE_CURRENT_BINARY_DIR}/rundir --component obs_irt > /dev/null
  COMMENT "rundir install")
install(TARGETS irt COMPONENT obs_irt DESTINATION lib)
