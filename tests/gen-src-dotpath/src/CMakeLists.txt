cmake_minimum_required(VERSION 3.10)
project(t LANGUAGES CXX)
get_filename_component(_dst "${PROJECT_BINARY_DIR}/./gen.cpp" ABSOLUTE)
get_filename_component(_srcin "${CMAKE_CURRENT_SOURCE_DIR}/./gen.cpp.in" ABSOLUTE)
message(STATUS "DST=[${_dst}] SRCIN=[${_srcin}]")
add_custom_command(OUTPUT "${_dst}"
  COMMAND "${CMAKE_COMMAND}" -E copy "${_srcin}" "${_dst}"
  DEPENDS "${_srcin}" VERBATIM)
add_executable(t main.cpp "${PROJECT_BINARY_DIR}/./gen.cpp")
