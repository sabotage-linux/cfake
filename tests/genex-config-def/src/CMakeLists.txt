cmake_minimum_required(VERSION 3.10)
project(t LANGUAGES CXX)
add_library(lib lib.cpp)
set_property(TARGET lib APPEND PROPERTY COMPILE_DEFINITIONS
  $<$<CONFIG:Release>: _RELEASE>
  $<$<CONFIG:Debug>: _DEBUG>)
add_executable(t main.cpp)
target_link_libraries(t lib)
