cmake_minimum_required(VERSION 3.20)
project(optcache C)
# Oracle: option() writes a CACHE entry; later reads see the cache
# value unless a normal variable shadows it. Neovim third-party
# relies on this: pass1 -DUSE_BUNDLED=OFF, pass2 no -D must still
# read OFF so no ExternalProject_Add download targets appear.
option(USE_BUNDLED "Use bundled deps." ON)
option(USE_BUNDLED_GPERF "Use bundled gperf." ${USE_BUNDLED})
message(STATUS "USE_BUNDLED=[${USE_BUNDLED}]")
message(STATUS "USE_BUNDLED_GPERF=[${USE_BUNDLED_GPERF}]")
if(USE_BUNDLED_GPERF)
  message(WARNING "GPERF BUNDLED-ON (would download)")
else()
  message(STATUS "GPERF OFF-OK")
endif()
set(MYOPT ON)
option(MYOPT "doc" OFF)
message(STATUS "MYOPT shadow-on=[${MYOPT}]")
set(MYOPT2 OFF)
option(MYOPT2 "doc" ON)
message(STATUS "MYOPT2 shadow-off=[${MYOPT2}]")
