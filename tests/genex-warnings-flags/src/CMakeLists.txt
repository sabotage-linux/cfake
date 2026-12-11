cmake_minimum_required(VERSION 3.5)
project(genexwarningsflags C CXX)
add_library(PlatformModuleInternal INTERFACE)
function(add_compiler_dependent_flags target target_scope)
  cmake_parse_arguments(arg "" "" "COMPILERS;OPTIONS;CONDITIONS;COMMON_CONDITIONS;LANGUAGES" ${ARGN})
  message(STATUS "GWF compilers=[${arg_COMPILERS}] options=[${arg_OPTIONS}] conds=[${arg_CONDITIONS}] common=[${arg_COMMON_CONDITIONS}] langs=[${arg_LANGUAGES}]")
endfunction()
function(set_warnings_flags target target_scope)
  set(common_conditions "$<NOT:$<BOOL:$<TARGET_PROPERTY:QT_SKIP_WARNINGS_ARE_ERRORS>>>")
  set(clang_msvc_args "$<NOT:$<BOOL:$<TARGET_PROPERTY:Qt6::PlatformCommonInternal,_qt_internal_clang_msvc_frontend>>>")
  if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    add_compiler_dependent_flags("${target}" ${target_scope}
      COMPILERS GNU
              OPTIONS
              -Werror
      COMMON_CONDITIONS
          ${common_conditions}
          ${clang_msvc_args}
      LANGUAGES CXX
    )
  endif()
endfunction()
set_warnings_flags(PlatformModuleInternal INTERFACE)
message(STATUS "GWF done")
