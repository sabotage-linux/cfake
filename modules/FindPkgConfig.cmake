# pkg_check_modules is implemented natively by cmake-repl (direct pkg-config
# invocation, honoring PKG_CONFIG_LIBDIR / PKG_CONFIG_SYSROOT_DIR).
# This file makes include(FindPkgConfig) succeed.
if(DEFINED _CMAKE_REPL_FINDPKGCONFIG_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDPKGCONFIG_INCLUDED 1)
set(PKG_CONFIG_FOUND TRUE)
