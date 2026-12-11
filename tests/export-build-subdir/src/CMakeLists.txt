cmake_minimum_required(VERSION 3.5)
project(exportbuildsubdir C)
add_library(foo foo.c)
export(TARGETS foo FILE lib/cmake/Foo/FooTargets.cmake)
