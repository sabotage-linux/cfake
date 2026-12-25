# Internal CheckSourceCompiles shim (native check_*_source_compiles already registered).
if(DEFINED _CMAKE_CFAKE_CHECKSOURCECOMPILES_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_CHECKSOURCECOMPILES_INCLUDED 1)
