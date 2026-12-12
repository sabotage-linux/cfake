add_library(sublib STATIC sub.cpp)
set_target_properties(sublib PROPERTIES LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/customlib" ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/customlib")
add_executable(subexe submain.cpp)
target_link_libraries(subexe PRIVATE sublib)
