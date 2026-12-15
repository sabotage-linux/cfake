# pkg_check_modules is implemented natively by cmake-repl (direct pkg-config
# invocation, honoring PKG_CONFIG_LIBDIR / PKG_CONFIG_SYSROOT_DIR).
if(DEFINED _CMAKE_REPL_FINDPKGCONFIG_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDPKGCONFIG_INCLUDED 1)
find_program(PKG_CONFIG_EXECUTABLE NAMES pkg-config)
if(NOT PKG_CONFIG_EXECUTABLE OR PKG_CONFIG_EXECUTABLE MATCHES "NOTFOUND")
  set(PKG_CONFIG_EXECUTABLE "pkg-config")
endif()
set(PKG_CONFIG_FOUND TRUE)
set(PKGCONFIG_FOUND TRUE)
