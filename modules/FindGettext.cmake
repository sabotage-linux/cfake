# Gettext tools via find_program (msgfmt/msgmerge). Sets
# GETTEXT_FOUND, GETTEXT_MSGMERGE_EXECUTABLE, GETTEXT_MSGFMT_EXECUTABLE
# and GETTEXT_CREATE_TRANSLATIONS macro (custom commands per .po file).
if(DEFINED _CMAKE_CFAKE_FINDGETTEXT_INCLUDED)
  return()
endif()
set(_CMAKE_CFAKE_FINDGETTEXT_INCLUDED 1)
find_program(GETTEXT_MSGMERGE_EXECUTABLE NAMES msgmerge)
find_program(GETTEXT_MSGFMT_EXECUTABLE NAMES msgfmt)
if(GETTEXT_MSGMERGE_EXECUTABLE AND GETTEXT_MSGFMT_EXECUTABLE
   AND NOT GETTEXT_MSGMERGE_EXECUTABLE MATCHES "NOTFOUND"
   AND NOT GETTEXT_MSGFMT_EXECUTABLE MATCHES "NOTFOUND")
  set(GETTEXT_FOUND TRUE)
endif()
if(GETTEXT_MSGFMT_EXECUTABLE AND NOT GETTEXT_MSGFMT_EXECUTABLE MATCHES "NOTFOUND")
  execute_process(COMMAND "${GETTEXT_MSGFMT_EXECUTABLE}" --version
    OUTPUT_VARIABLE _gettext_msgfmt_version_out
    ERROR_QUIET OUTPUT_STRIP_TRAILING_WHITESPACE)
  string(REGEX MATCH "[0-9]+\.[0-9]+\.[0-9]+" GETTEXT_VERSION_STRING "${_gettext_msgfmt_version_out}")
  if(NOT GETTEXT_VERSION_STRING)
    string(REGEX MATCH "[0-9]+\.[0-9]+" GETTEXT_VERSION_STRING "${_gettext_msgfmt_version_out}")
  endif()
  if(NOT GETTEXT_VERSION_STRING)
    string(REGEX MATCH "[0-9]+" GETTEXT_VERSION_STRING "${_gettext_msgfmt_version_out}")
  endif()
endif()
find_package_handle_standard_args(Gettext REQUIRED_VARS GETTEXT_MSGMERGE_EXECUTABLE GETTEXT_MSGFMT_EXECUTABLE VERSION_VAR GETTEXT_VERSION_STRING)
macro(GETTEXT_CREATE_TRANSLATIONS _pot _lins)
  foreach(_ling ${ARGN})
    get_filename_component(_ling_we ${_ling} NAME_WE)
    get_filename_component(_ling_dir ${_ling} DIRECTORY)
    set(_gmo ${_ling_dir}/${_ling_we}.gmo)
    add_custom_command(OUTPUT ${_gmo}
      COMMAND ${GETTEXT_MSGFMT_EXECUTABLE} -o ${_gmo} ${_ling}
      DEPENDS ${_ling} VERBATIM)
    list(APPEND _gettext_outputs ${_gmo})
  endforeach()
  if(DEFINED _gettext_outputs)
    add_custom_target(translations ALL DEPENDS ${_gettext_outputs})
  endif()
endmacro()
