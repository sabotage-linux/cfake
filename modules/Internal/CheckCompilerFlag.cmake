# Internal CheckCompilerFlag shim. Real module is Modules/Internal/CheckCompilerFlag.cmake.
# check_compiler_flag is already native in cfake; this file only needs to exist for include().
if(DEFINED _CMAKE_CFAKE_CHECKCOMPILERFLAG_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_CHECKCOMPILERFLAG_INCLUDED 1)
