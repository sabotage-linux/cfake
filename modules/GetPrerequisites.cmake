# GetPrerequisites: upstream parses ldd/objdump output. cmake-repl projects
# using it only for install-time prerequisite listing: stub that records
# nothing (link lines already carry the real dependencies).
if(DEFINED _CMAKE_REPL_GETPREREQUISITES_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_GETPREREQUISITES_INCLUDED 1)
function(get_prerequisites _target _result _exclude_dirs _resolve)
  set(${_result} "" PARENT_SCOPE)
endfunction()
function(is_system_module _mod _result)
  set(${_result} FALSE PARENT_SCOPE)
endfunction()
