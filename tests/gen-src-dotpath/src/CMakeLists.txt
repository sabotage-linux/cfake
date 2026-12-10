cmake_minimum_required(VERSION 3.10)
project(t LANGUAGES CXX)
add_custom_command(OUTPUT "${PROJECT_BINARY_DIR}/./gen.cpp"
  COMMAND "${CMAKE_COMMAND}" -E copy "${CMAKE_CURRENT_SOURCE_DIR}//gen.cpp.in" "${PROJECT_BINARY_DIR}/./gen.cpp"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}//gen.cpp.in" VERBATIM)
add_executable(t main.cpp "${PROJECT_BINARY_DIR}/./gen.cpp")
