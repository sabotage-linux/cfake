# Minimal CHECK_COMPILER_FLAG_COMMON_PATTERNS: our check_* probes are
# compile/link success based and never parse compiler warnings, so the
# FAIL_REGEX list is empty in effect. The variable is still set.
if(DEFINED _CMAKE_CFAKE_CHECKCOMPILERFLAGPATTERNS_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_CHECKCOMPILERFLAGPATTERNS_INCLUDED 1)
macro(CHECK_COMPILER_FLAG_COMMON_PATTERNS _VAR)
  set(${_VAR} "")
endmacro()
