# InstallRequiredSystemLibraries: upstream installs MSVC runtime libs.
# On non-MSVC toolchains it is a no-op. cfake: no-op unconditionally.
if(DEFINED _CFAKE_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED)
  return()
endif()
set(_CFAKE_INSTALLREQUIREDSYSTEMLIBRARIES_INCLUDED 1)
