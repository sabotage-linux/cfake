# Internal CheckSourceRuns shim: check_source_runs is native in the evaluator.
# Real CMake ships Modules/Internal/CheckSourceRuns.cmake; include(CheckSourceRuns) resolves here.
if(DEFINED _CFAKE_CHECKSOURCERUNS_INCLUDED)
  return()
endif()
set(_CFAKE_CHECKSOURCERUNS_INCLUDED 1)
