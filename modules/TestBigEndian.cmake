# test_big_endian(<var>) is implemented natively by cmake-repl:
# a compile probe over __BYTE_ORDER__/__ORDER_BIG_ENDIAN__ (never runs code).
if(DEFINED _CMAKE_REPL_TESTBIGENDIAN_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_TESTBIGENDIAN_INCLUDED 1)
