cmake_minimum_required(VERSION 3.20)
project(unitydeep C CXX)
# Unity (.cpp-including file in binary dir) -> sub/part.cpp ->
# sub/Local.h -> <pal/LogMacros.h> (forwarding copy). No
# add_dependencies on the forwarding target; the object must
# carry the forwarding header via the header-scan closure.
# The include dir for sub/ is the source dir only, mirroring
# WebKit where URLParser.cpp sits in platform/ and includes
# Logging.h from the same source dir.
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" "#define LOG_OK 42\n")
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" VERBATIM)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/Unity00.cpp" "#include \"sub/part.cpp\"\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/part.cpp" "#include \"Local.h\"\nint partfn(void){return LOG_OK;}\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/Local.h" "#include <pal/LogMacros.h>\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int partfn(void);\nint main(){return partfn()==42?0:1;}\n")
add_executable(app main.cpp "${CMAKE_BINARY_DIR}/Unity00.cpp")
target_include_directories(app PRIVATE "${CMAKE_BINARY_DIR}/ForwardingHeaders" "${CMAKE_CURRENT_SOURCE_DIR}")
