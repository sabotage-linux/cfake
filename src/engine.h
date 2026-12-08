#ifndef ENGINE_H
#define ENGINE_H
#include <lua.h>
#include "probe.h"
int run_cmake(Toolchain *tc, const char *srcdir, const char *builddir,
              char **defines, int ndefines, const char *prefix_override, const char *argv0, int list_mode, const char *scriptfile);
const char *repl_share_dir(const char *argv0);
#endif
