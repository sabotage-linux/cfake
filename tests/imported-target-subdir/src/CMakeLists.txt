cmake_minimum_required(VERSION 3.10)
project(its NONE)
add_library(Foo::Bar SHARED IMPORTED)
add_subdirectory(../ext/child child)
