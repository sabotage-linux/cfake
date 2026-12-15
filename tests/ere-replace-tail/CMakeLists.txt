cmake_minimum_required(VERSION 3.5)
project(ert C)
# Many replacements grow the buffer; the tail copy after the last
# match must reallocate too. Regression: innoextract VersionScript
# REGEX REPLACE on the LICENSE text corrupted the heap.
set(long "")
foreach(i RANGE 1 60)
  string(APPEND long "abcdefghijklmnopqrstuvwxyz0123456789")
endforeach()
set(txt "${long}TAILMARKER${long}")
string(REGEX REPLACE "abcdefghijklmnopqrstuvwxyz0123456789" "XX" out "${txt}")
string(LENGTH "${out}" n)
if(n LESS 100)
  message(FATAL_ERROR "ere replace tail corrupt len=${n}")
endif()
if(NOT out MATCHES "TAILMARKER")
  message(FATAL_ERROR "tail marker lost")
endif()
add_executable(ert main.c)
