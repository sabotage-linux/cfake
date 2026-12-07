#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <lua.h>
#include <lauxlib.h>
#include "probe.h"
#include "emit.h"
/* Emission lives in eval.lua (repl_emit_files). C only drives Lua and
   reports errors. The generated Makefile never calls cmake-repl. */
int emit_all(lua_State *L, Toolchain *tc, const char *srcdir, const char *builddir, int list_mode) {
  (void)tc;
  lua_getglobal(L, "repl_main");
  if (!lua_isfunction(L, -1)) { fprintf(stderr, "cmake-repl: error: repl_main not defined in eval.lua\n"); return 1; }
  lua_pushstring(L, srcdir); lua_pushstring(L, builddir);
  lua_getglobal(L, "repl"); lua_getfield(L, -1, "toolchain"); lua_call(L, 0, 1); lua_remove(L, -2);
  if (lua_pcall(L, 3, 0, 0) != 0) {
    fprintf(stderr, "cmake-repl: error: %s\n", lua_tostring(L, -1));
    return 1;
  }
  if (list_mode) {
    lua_getglobal(L, "repl_list_vars");
    if (!lua_isfunction(L, -1)) { fprintf(stderr, "cmake-repl: error: repl_list_vars not defined in eval.lua\n"); return 1; }
    if (lua_pcall(L, 0, 0, 0) != 0) {
      fprintf(stderr, "cmake-repl: error: %s\n", lua_tostring(L, -1));
      return 1;
    }
    return 0;
  }
  lua_getglobal(L, "repl_emit_files");
  if (!lua_isfunction(L, -1)) { fprintf(stderr, "cmake-repl: error: repl_emit_files not defined in eval.lua\n"); return 1; }
  lua_pushstring(L, srcdir); lua_pushstring(L, builddir);
  if (lua_pcall(L, 2, 0, 0) != 0) {
    fprintf(stderr, "cmake-repl: error: %s\n", lua_tostring(L, -1));
    return 1;
  }
  return 0;
}
