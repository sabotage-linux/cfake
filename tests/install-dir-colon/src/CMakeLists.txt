cmake_minimum_required(VERSION 3.5)
project(idc NONE)
install(DIRECTORY :${CMAKE_CURRENT_SOURCE_DIR}/sub DESTINATION include FILES_MATCHING PATTERN "*.h")
