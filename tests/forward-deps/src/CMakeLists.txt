cmake_minimum_required(VERSION 3.20)
project(forwarddeps C CXX)
# add_dependencies before the library target exists (WebKit PAL/JSC
# shape: WEBKIT_MAKE_FORWARDING_HEADERS runs the add_dependencies
# inside the function before WEBKIT_FRAMEWORK_DECLARE creates the
# library in some orders). Oracle records the edge regardless of
# order; the dep must reach the object rules.
add_custom_target(PALForwardingHeaders ALL COMMAND ${CMAKE_COMMAND} -E echo hi)
add_dependencies(PAL PALForwardingHeaders)
add_library(PAL STATIC pal.cpp)
get_target_property(_d PAL DEPENDS_ON)
if(NOT _d STREQUAL "PALForwardingHeaders")
  message(FATAL_ERROR "forward add_dependencies lost: PAL DEPENDS_ON=[${_d}]")
endif()
add_executable(app main.cpp)
target_link_libraries(app PRIVATE PAL)
