if(NOT TARGET Foo::Bar)
  message(FATAL_ERROR "imported target from parent directory not visible")
endif()
message(STATUS "IMPORTED_VISIBLE")
