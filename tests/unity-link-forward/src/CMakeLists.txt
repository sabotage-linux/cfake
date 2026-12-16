cmake_minimum_required(VERSION 3.20)
project(unitylinkforward C CXX)
# WebCore shape: PAL forwarding headers, WebCore links PAL.
# pal/LogMacros.h reaches WebCore only through
# Unity -> sub/part.cpp -> sub/Local.h -> <pal/LogMacros.h>.
# The WebCore object must depend on the forwarding header file
# (direct gdep) even though WebCore has no add_dependencies on
# PALForwardingHeaders. Oracle gates via the PAL link closure.
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/pal/orig.h" "#define LOG_OK 42\n")
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/pal/orig.h" "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/pal/orig.h" VERBATIM)
add_custom_target(PALForwardingHeaders ALL DEPENDS "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h")
add_dependencies(PAL PALForwardingHeaders)
add_library(PAL STATIC pal/pal.cpp)
target_include_directories(PAL PUBLIC "${CMAKE_BINARY_DIR}/ForwardingHeaders")
set(WebCore_LIBRARIES PAL)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/Unity00.cpp" "#include \"sub/part.cpp\"\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/part.cpp" "#include \"Local.h\"\nint partfn(void){return LOG_OK;}\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/Local.h" "#include <pal/LogMacros.h>\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int partfn(void);\nint main(){return partfn()==42?0:1;}\n")
add_library(WebCore STATIC "${CMAKE_BINARY_DIR}/Unity00.cpp")
target_include_directories(WebCore PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/sub")
target_link_libraries(WebCore ${WebCore_LIBRARIES})
add_executable(app main.cpp)
target_link_libraries(app PRIVATE WebCore)
