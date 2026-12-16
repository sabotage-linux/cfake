cmake_minimum_required(VERSION 3.20)
project(unityheaderdeps C CXX)
# Forwarding-style generated header: only its original exists at
# configure time. The copy rule creates pal/LogMacros.h at build time.
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" "#define LOG_OK 42\n")
file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal")
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sub/orig.h" VERBATIM)
add_custom_target(fwdheaders ALL DEPENDS "${CMAKE_BINARY_DIR}/ForwardingHeaders/pal/LogMacros.h")
# Unity file includes a .cpp which includes the forwarding header
# through a local header. The object must depend on the forwarding
# header even though the unity text never names it.
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/Unity00.cpp" "#include \"sub/part.cpp\"\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/part.cpp" "#include \"Local.h\"\nint partfn(void){return LOG_OK;}\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/sub/Local.h" "#include <pal/LogMacros.h>\n")
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int partfn(void);\nint main(){return partfn()==42?0:1;}\n")
add_executable(app main.cpp "${CMAKE_BINARY_DIR}/Unity00.cpp")
target_include_directories(app PRIVATE "${CMAKE_BINARY_DIR}/ForwardingHeaders" "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/sub")
add_dependencies(app fwdheaders)
