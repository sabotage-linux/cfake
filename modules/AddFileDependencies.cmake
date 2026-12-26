# cfake module: add_file_dependencies(<source> <files>...)
# Attaches explicit object-level dependencies to a source file. This is
# the modern spelling of the deprecated macro_add_file_dependencies.
if(DEFINED _CFAKE_ADDFILEDEPENDENCIES_INCLUDED)
  return()
endif()
set(_CFAKE_ADDFILEDEPENDENCIES_INCLUDED 1)
macro(add_file_dependencies _file)
  set_property(SOURCE "${_file}" APPEND PROPERTY OBJECT_DEPENDS "${ARGN}")
endmacro()
