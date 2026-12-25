# Threads on POSIX compilers: check whether pthread functions are already
# in libc (upstream FindThreads does this first), else use -pthread.
if(DEFINED _CMAKE_CFAKE_FINDTHREADS_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_FINDTHREADS_INCLUDED 1)
set(Threads_FOUND FALSE)
set(_PTHREAD_TEST_SOURCE "
#include <pthread.h>
static void* test_func(void* data) { return data; }
int main(void) {
  pthread_t thread;
  pthread_create(&thread, NULL, test_func, NULL);
  pthread_detach(thread);
  pthread_cancel(thread);
  pthread_join(thread, NULL);
  pthread_atfork(NULL, NULL, NULL);
  pthread_exit(NULL);
  return 0;
}
")
if(CMAKE_C_COMPILER_LOADED)
  include(CheckCSourceCompiles)
  check_c_source_compiles("${_PTHREAD_TEST_SOURCE}" CMAKE_HAVE_LIBC_PTHREAD)
elseif(CMAKE_CXX_COMPILER_LOADED)
  include(CheckCXXSourceCompiles)
  check_cxx_source_compiles("${_PTHREAD_TEST_SOURCE}" CMAKE_HAVE_LIBC_PTHREAD)
endif()
if(CMAKE_HAVE_LIBC_PTHREAD)
  set(CMAKE_THREAD_LIBS_INIT "")
  set(Threads_FOUND TRUE)
  set(THREADS_FOUND TRUE)
  set(CMAKE_HAVE_LIBC_PTHREAD TRUE)
else()
  set(CMAKE_THREAD_LIBS_INIT "-pthread")
  set(THREADS_PREFER_PTHREAD_FLAG TRUE)
  set(Threads_FOUND TRUE)
  set(THREADS_FOUND TRUE)
  set(CMAKE_HAVE_THREADS_LIBRARY TRUE)
  set(THREADS_HAVE_PTHREAD_ARG TRUE)
endif()
if(Threads_FOUND)
  set(CMAKE_USE_PTHREADS_INIT 1)
  set(CMAKE_USE_PTHREADS TRUE)
endif()
include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(Threads DEFAULT_MSG Threads_FOUND)
if(THREADS_FOUND AND NOT TARGET Threads::Threads)
  add_library(Threads::Threads INTERFACE IMPORTED)
  if(THREADS_HAVE_PTHREAD_ARG)
    set_target_properties(Threads::Threads PROPERTIES
      INTERFACE_COMPILE_OPTIONS "-pthread")
  endif()
  if(CMAKE_THREAD_LIBS_INIT)
    set_target_properties(Threads::Threads PROPERTIES
      INTERFACE_LINK_LIBRARIES "${CMAKE_THREAD_LIBS_INIT}")
  endif()
endif()
