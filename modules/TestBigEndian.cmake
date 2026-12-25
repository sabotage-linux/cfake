# test_big_endian(<var>) is implemented natively by cfake:
# a compile probe over __BYTE_ORDER__/__ORDER_BIG_ENDIAN__ (never runs code).
if(DEFINED _CFAKE_TESTBIGENDIAN_INCLUDED)
  return()
endif()
set(_CFAKE_TESTBIGENDIAN_INCLUDED 1)
