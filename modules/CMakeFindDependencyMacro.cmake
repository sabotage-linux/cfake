# find_dependency: used inside package config files to find a dependency.
# Mirrors upstream: find_package with the same arguments; on failure the
# including config file is expected to notice <pkg>_FOUND and bail out.
macro(find_dependency pkg)
  find_package(${pkg} ${ARGN})
  if(NOT ${pkg}_FOUND)
    set(${pkg}_FOUND FALSE)
  endif()
endmacro()
