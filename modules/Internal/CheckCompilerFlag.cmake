# Internal CheckCompilerFlag shim. Real module is Modules/Internal/CheckCompilerFlag.cmake.
# check_compiler_flag is already native in cmake-repl; this file only needs to exist for include().
if(DEFINED _CMAKE_REPL_CHECKCOMPILERFLAG_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_CHECKCOMPILERFLAG_INCLUDED 1)
