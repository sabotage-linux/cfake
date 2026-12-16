cmake_minimum_required(VERSION 3.20)
project(envcmd C)
# COMMAND ${CMAKE_COMMAND} -E env LUA_CPATH=... luajit gen.lua
# is a raw shell env assignment, not cmake -E env syntax.
# Oracle runs the tokens verbatim: env word, assignments, real cmd.
# Neovim .deps third-party uses cmake -E env this way at install.
add_custom_target(envgen ALL
  COMMAND ${CMAKE_COMMAND} -E env LUA_CPATH=/lib/lua/5.1/?.so\;\; FOO=bar ${CMAKE_COMMAND} -E echo hello
  BYPRODUCTS "${CMAKE_CURRENT_BINARY_DIR}/envgen.out")
