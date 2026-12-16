cmake_minimum_required(VERSION 3.20)
project(lrin C)
# Neovim pattern: list(REMOVE_ITEM NVIM_SOURCES ${to_remove}) where
# to_remove accumulates absolute paths. When the variable is empty
# or unset, REMOVE_ITEM must leave the list unchanged.
# Also: conditional append inside foreach with if(NOT WIN32 ...).
set(L a.c b.c win.c)
set(to_remove "")
foreach(s ${L})
  get_filename_component(f ${s} NAME)
  if(NOT WIN32 AND ${f} MATCHES "^(win.c)$")
    list(APPEND to_remove ${s})
  endif()
endforeach()
message(STATUS "to_remove=[${to_remove}]")
list(REMOVE_ITEM L ${to_remove})
message(STATUS "after=[${L}]")
# empty to_remove case
list(REMOVE_ITEM L)
message(STATUS "after2=[${L}]")
