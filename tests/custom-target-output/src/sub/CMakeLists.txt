configure_file(in.txt.in out.txt)
add_custom_command(OUTPUT gen.txt COMMAND cp ${CMAKE_CURRENT_BINARY_DIR}/out.txt gen.txt DEPENDS ${CMAKE_CURRENT_BINARY_DIR}/out.txt)
add_custom_target(desktop ALL DEPENDS gen.txt)
