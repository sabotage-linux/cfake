# ZLIB: pkg-config first (zlib), then -lz probe. Sets ZLIB_FOUND,
# ZLIB_INCLUDE_DIRS, ZLIB_INCLUDE_DIR, ZLIB_LIBRARIES, ZLIB_LIBRARY.
# Implemented in the evaluator fallback; this module only steers the
# pkg-config module name and legacy variable spellings.
if(DEFINED _CMAKE_REPL_FINDZLIB_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDZLIB_INCLUDED 1)
# All real work happens in repl_find_fallback (see eval.lua); the
# find_package wrapper re-runs it when ZLIB_FOUND stays unset/false.
set(ZLIB_FOUND FALSE)
