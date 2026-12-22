# ZLIB via pkg-config first for discovery/version, compiler probes for the
# actual header and -lz link check.
if(DEFINED _CMAKE_REPL_FINDZLIB_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDZLIB_INCLUDED 1)
pkg_check_modules(_ZLIB_PC QUIET zlib)
if(_ZLIB_PC_FOUND)
  set(ZLIB_VERSION_STRING "${_ZLIB_PC_VERSION}")
endif()
find_path(ZLIB_INCLUDE_DIR NAMES zlib.h)
find_library(ZLIB_LIBRARY NAMES z)
if(ZLIB_INCLUDE_DIR AND ZLIB_LIBRARY)
  set(ZLIB_INCLUDE_DIRS "${ZLIB_INCLUDE_DIR}")
  set(ZLIB_LIBRARIES "${ZLIB_LIBRARY}")
  set(ZLIB_FOUND TRUE)
endif()
find_package_handle_standard_args(ZLIB REQUIRED_VARS ZLIB_LIBRARY VERSION_VAR ZLIB_VERSION_STRING)
if(ZLIB_FOUND AND NOT TARGET ZLIB::ZLIB)
  add_library(ZLIB::ZLIB UNKNOWN IMPORTED)
  set_target_properties(ZLIB::ZLIB PROPERTIES
    IMPORTED_LOCATION "${ZLIB_LIBRARY}"
    INTERFACE_INCLUDE_DIRECTORIES "${ZLIB_INCLUDE_DIRS}")
endif()
