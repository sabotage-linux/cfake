add_library(objlib OBJECT common/foo.cpp ../next/bar.cpp)
target_sources(objlib PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../next/bar.cpp)
