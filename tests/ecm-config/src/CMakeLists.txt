cmake_minimum_required(VERSION 3.20)
project(ecmtest C)
# Config packages installed as <prefix>/share/<Pkg>/cmake/<Pkg>Config.cmake
# (ECM layout) must be found by find_package config mode.
# The test installs a fake ECM-like tree into the build dir prefix
# layout is not writable here; instead point CMAKE_PREFIX_PATH at a
# staged tree written by file(WRITE) under the binary dir.
set(_stage "${CMAKE_BINARY_DIR}/stage")
file(MAKE_DIRECTORY "${_stage}/share/ECM/cmake")
file(WRITE "${_stage}/share/ECM/cmake/ECMConfig.cmake"
  "get_filename_component(PACKAGE_PREFIX_DIR \"\${CMAKE_CURRENT_LIST_DIR}/../../..\" ABSOLUTE)\nset(ECM_KDE_MODULE_DIR \"\${PACKAGE_PREFIX_DIR}/share/ECM/kde-modules/\")\nset(ECM_MODULE_PATH \"\${PACKAGE_PREFIX_DIR}/share/ECM/modules/\" \"\${ECM_KDE_MODULE_DIR}\")\nset(ECM_FOUND TRUE)\n")
file(MAKE_DIRECTORY "${_stage}/share/ECM/kde-modules")
file(WRITE "${_stage}/share/ECM/kde-modules/KDEInstallDirs.cmake" "set(KDE_INSTALL_DIRS_OK TRUE)\n")
set(CMAKE_INSTALL_PREFIX "${_stage}")
find_package(ECM 5.29.0 NO_MODULE)
if(NOT ECM_FOUND)
  message(FATAL_ERROR "ECM config not found via share/<Pkg>/cmake layout")
endif()
if(NOT ECM_KDE_MODULE_DIR)
  message(FATAL_ERROR "ECM_KDE_MODULE_DIR empty after config")
endif()
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})
include(KDEInstallDirs)
if(NOT KDE_INSTALL_DIRS_OK)
  message(FATAL_ERROR "KDEInstallDirs not included via ECM_MODULE_PATH")
endif()
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.c" "int main(void){return 0;}\n")
add_executable(ecmtest main.c)
