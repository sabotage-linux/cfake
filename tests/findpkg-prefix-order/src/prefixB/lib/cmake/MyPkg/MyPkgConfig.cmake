set(MYPKG_MARKER "B")
set(MYPKG_FOUND TRUE)
add_library(MyPkg::mypkg UNKNOWN IMPORTED)
set_target_properties(MyPkg::mypkg PROPERTIES IMPORTED_LIBNAME "-lm")
