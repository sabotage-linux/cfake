add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/gen.txt"
  COMMAND mytool
  COMMAND ${CMAKE_COMMAND} -E touch "${CMAKE_CURRENT_BINARY_DIR}/gen.txt"
  DEPENDS mytool
  VERBATIM)
add_custom_target(gen_tgt ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/gen.txt")
