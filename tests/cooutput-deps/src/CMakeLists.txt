cmake_minimum_required(VERSION 3.20)
project(cooutputdeps C CXX)
# One add_custom_command produces BOTH a .cpp (in sources) and its
# header (included by the .cpp). The .cpp object must depend on
# the header output too, or it races the generator under -j
# (WebKit messages: WebCookieManager.messagesMessageReceiver.cpp
# includes WebCookieManagerMessages.h, same OUTPUT rule).
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/gen.py" "import sys\nopen(sys.argv[1],'w').write('#include \"gen.h\"\\nint genfn(void){return GEN_OK;}\\n')\nopen(sys.argv[2],'w').write('#define GEN_OK 42\\n')\n")
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/gen.cpp" "${CMAKE_BINARY_DIR}/gen.h"
  COMMAND ${CMAKE_COMMAND} -E env python3 "${CMAKE_CURRENT_SOURCE_DIR}/gen.py" "${CMAKE_BINARY_DIR}/gen.cpp" "${CMAKE_BINARY_DIR}/gen.h"
  DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/gen.py" VERBATIM)
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.cpp" "int genfn(void);\nint main(){return genfn()==42?0:1;}\n")
add_executable(app main.cpp "${CMAKE_BINARY_DIR}/gen.cpp")
target_include_directories(app PRIVATE "${CMAKE_BINARY_DIR}")
