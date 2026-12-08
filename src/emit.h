#ifndef EMIT_H
#define EMIT_H
#include "probe.h"
int emit_all(lua_State *L, Toolchain *tc, const char *srcdir, const char *builddir, int list_mode, const char *scriptfile);
#endif
