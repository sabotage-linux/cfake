cmake_minimum_required(VERSION 3.10)
project(t LANGUAGES CXX)
add_library(lib lib.cpp)
option(ENABLE_WERROR "werror" OFF)
target_compile_options(lib PRIVATE
  $<$<OR:$<CXX_COMPILER_ID:GNU>,$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>>:
    -Wall $<$<BOOL:${ENABLE_WERROR}>:-Werror>>
  $<$<CXX_COMPILER_ID:MSVC>:
    /W4 $<$<BOOL:${ENABLE_WERROR}>:/WX>>)
add_executable(t main.cpp)
target_link_libraries(t lib)
