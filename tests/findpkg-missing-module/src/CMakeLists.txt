cmake_minimum_required(VERSION 3.10)
project(findpkgmissingmodule C)
find_package(SWIG 4 QUIET)
add_executable(prog main.c)
