# InstallRequiredSystemLibraries: upstream installs MSVC runtime libs.
# On non-MSVC toolchains it is a no-op. cfake: no-op unconditionally.
if(DEFINED _CMAKE_CFAKE_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED 1)
