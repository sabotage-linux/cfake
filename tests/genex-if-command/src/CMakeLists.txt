cmake_minimum_required(VERSION 3.16)
project(genexifcmd LANGUAGES CXX)
add_library(mylib STATIC lib.cpp)
set_target_properties(mylib PROPERTIES AUTOUIC OFF)
set(dummyfile "${CMAKE_CURRENT_BINARY_DIR}/mylib_autogen/ui_property_check_timestamp")
add_custom_command(OUTPUT ${dummyfile}
  COMMAND ${CMAKE_COMMAND} -E make_directory "${CMAKE_CURRENT_BINARY_DIR}/mylib_autogen"
  COMMAND ${CMAKE_COMMAND} -E touch ${dummyfile}
  COMMAND "$<IF:$<BOOL:$<TARGET_PROPERTY:mylib,AUTOUIC>>,${CMAKE_COMMAND};-E;echo;Error enabled,${CMAKE_COMMAND};-E;true>"
  COMMAND_EXPAND_LISTS
  VERBATIM)
add_custom_target(mylib_ui_property_check ALL DEPENDS ${dummyfile})
