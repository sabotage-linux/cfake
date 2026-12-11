# FindPython: upstream alias of FindPython3 (Python renamed to Python3).
# Delegate to the bundled FindPython3 module, then publish the
# Python_* spellings Qt and other projects read.
include(FindPython3)
if(Python3_FOUND)
  set(Python_FOUND TRUE)
  set(Python_EXECUTABLE "${Python3_EXECUTABLE}")
  set(Python_VERSION "${Python3_VERSION}")
  set(Python_VERSION_STRING "${Python3_VERSION_STRING}")
  set(Python_INCLUDE_DIRS "${Python3_INCLUDE_DIRS}")
  set(Python_INCLUDE_DIR "${Python3_INCLUDE_DIR}")
  set(Python_LIBRARIES "${Python3_LIBRARIES}")
  set(Python_LIBRARY "${Python3_LIBRARY}")
  set(Python_Interpreter_FOUND TRUE)
  if(NOT TARGET Python::Interpreter)
    add_executable(Python::Interpreter IMPORTED)
    set_target_properties(Python::Interpreter PROPERTIES IMPORTED_LOCATION "${Python3_EXECUTABLE}")
  endif()
endif()
