set(MYPKG_FOUND TRUE)
set(MYPKG_MARKER "loaded")
add_library(MyPkg::mypkg UNKNOWN IMPORTED)
set_target_properties(MyPkg::mypkg PROPERTIES IMPORTED_LIBNAME "-lm")
