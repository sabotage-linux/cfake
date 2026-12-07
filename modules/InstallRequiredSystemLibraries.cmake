# InstallRequiredSystemLibraries: upstream installs MSVC runtime libs.
# On non-MSVC toolchains it is a no-op. cmake-repl: no-op unconditionally.
if(DEFINED _CMAKE_REPL_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED 1)
