# Minimal CMakePackageConfigHelpers for cmake-repl.
# configure_package_config_file and write_basic_package_version_file are
# handled directly by the evaluator (see eval.lua). This file exists so
# include(CMakePackageConfigHelpers) succeeds.
if(DEFINED _CMAKE_REPL_PKGCONFIG_HELPERS_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_PKGCONFIG_HELPERS_INCLUDED 1)
function(join_paths outvar)
  set(_joined "")
  foreach(_p IN LISTS ARGN)
    if(_joined STREQUAL "")
      set(_joined "${_p}")
    else()
      string(APPEND _joined "/${_p}")
    endif()
  endforeach()
  set(${outvar} "${_joined}" PARENT_SCOPE)
endfunction()
