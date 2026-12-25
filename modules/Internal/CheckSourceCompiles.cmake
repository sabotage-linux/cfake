# Internal CheckSourceCompiles shim (native check_*_source_compiles already registered).
if(DEFINED _CFAKE_CHECKSOURCECOMPILES_INCLUDED)
  return()
endif()
set(_CFAKE_CHECKSOURCECOMPILES_INCLUDED 1)
