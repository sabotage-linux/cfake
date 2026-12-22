# Threads on POSIX compilers: always use -pthread, which all POSIX
# compilers accept, for both compilation and linking.
if(DEFINED _CMAKE_REPL_FINDTHREADS_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDTHREADS_INCLUDED 1)
set(CMAKE_THREAD_LIBS_INIT "-pthread")
set(THREADS_PREFER_PTHREAD_FLAG TRUE)
set(Threads_FOUND TRUE)
set(THREADS_FOUND TRUE)
set(CMAKE_HAVE_THREADS_LIBRARY TRUE)
set(CMAKE_USE_PTHREADS_INIT TRUE)
set(CMAKE_USE_PTHREADS TRUE)
if(NOT TARGET Threads::Threads)
  add_library(Threads::Threads INTERFACE IMPORTED)
  set_target_properties(Threads::Threads PROPERTIES
    INTERFACE_COMPILE_OPTIONS "-pthread"
    INTERFACE_LINK_LIBRARIES "-pthread")
endif()
