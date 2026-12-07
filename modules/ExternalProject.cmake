# ExternalProject_Add downloads at build time; cmake-repl never downloads.
# Projects that include this module only for tests (e.g. znc) get a stub:
# ExternalProject_Add is a fatal error if actually called.
if(DEFINED _CMAKE_REPL_EXTERNALPROJECT_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_EXTERNALPROJECT_INCLUDED 1)
