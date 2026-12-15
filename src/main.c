#define _GNU_SOURCE 1
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>
#include <sched.h>
#include "probe.h"
#include "engine.h"

static char buf_a[4096], buf_b[4096], buf_c[4096];
static char *norm_path(char *dst) {
  /* Strip a trailing "/." and trailing slashes (but keep "/"). An in-tree
     build dir of "." otherwise becomes "<cwd>/." and path-prefix tests
     against "<cwd>/file" fail, leaving absolute spellings in rules. */
  size_t len = strlen(dst);
  while (len > 2 && dst[len-1] == '/') dst[--len] = 0;
  if (len > 2 && dst[len-2] == '/' && dst[len-1] == '.') dst[len-2] = 0;
  while (len > 2 && dst[len-1] == '/') dst[--len] = 0;
  return dst;
}
static const char *abspath(const char *p, char *dst, size_t n) {
  if (!p || !*p) p = ".";
  if (p[0] == '/') { snprintf(dst, n, "%s", p); return norm_path(dst); }
  char cwd[2048]; if (!getcwd(cwd, sizeof cwd)) cwd[0] = 0;
  if (strcmp(p, ".") == 0) { snprintf(dst, n, "%s", cwd); return norm_path(dst); }
  snprintf(dst, n, "%s/%s", cwd, p); return norm_path(dst);
}
static int dir_exists(const char *p) { /* use access on dir */
  return access(p, 4) == 0 && access(p, 0) == 0;
}
/* Pin the main process to one CPU when CFAKE_PIN_CPU is set.
   Value: a CPU number, or "off" to clear any inherited mask.
   Unset: leave affinity alone. Probe children inherit the mask;
   the job pool in probe.c resets child affinity where needed. */
static void pin_main_cpu(void) {
  const char *env = getenv("CFAKE_PIN_CPU");
  if (!env || !*env) return;
  cpu_set_t set;
  CPU_ZERO(&set);
  if (strcmp(env, "off") == 0) {
    for (int i = 0; i < CPU_SETSIZE; i++) CPU_SET(i, &set);
  } else {
    char *end = NULL;
    long cpu = strtol(env, &end, 10);
    if (!end || *end || cpu < 0 || cpu >= CPU_SETSIZE) return;
    CPU_SET((int)cpu, &set);
  }
  if (sched_setaffinity(0, sizeof set, &set) != 0)
    fprintf(stderr, "cfake: warning: cannot set affinity to '%s'\n", env);
}
int main(int argc, char **argv) {
  pin_main_cpu();
  char *defines[512]; int ndef = 0;
  const char *srcdir_arg = NULL, *builddir_arg = NULL, *prefix_arg = NULL;
  const char *script_arg = NULL;
  const char *install_dir = NULL;
  const char *component_arg = NULL;
  int list_mode = 0;
  for (int i = 1; i < argc; i++) {
    const char *a = argv[i];
    if (strcmp(a, "-D") == 0 && i + 1 < argc) {
      /* separate-arg form: -D NAME=VALUE (mono btls Makefile.am) */
      if (ndef < 510) defines[ndef++] = argv[++i];
    } else if (strncmp(a, "-D", 2) == 0 && a[2]) {
      if (ndef < 510) defines[ndef++] = (char *)a + 2;
    } else if (strcmp(a, "-S") == 0 && i + 1 < argc) srcdir_arg = argv[++i];
    else if (strncmp(a, "-S", 2) == 0 && a[2]) srcdir_arg = a + 2;
    else if (strcmp(a, "-B") == 0 && i + 1 < argc) builddir_arg = argv[++i];
    else if (strncmp(a, "-B", 2) == 0 && a[2]) builddir_arg = a + 2;
    else if (strncmp(a, "--prefix=", 9) == 0) prefix_arg = a + 9;
    else if (strcmp(a, "--prefix") == 0 && i + 1 < argc) prefix_arg = argv[++i];
    else if (strcmp(a, "--list-vars") == 0 || strcmp(a, "--list-cache") == 0 || strcmp(a, "-L") == 0) {
      /* ccmake-like knob listing: evaluate, print NAME TYPE VALUE KIND DOC, write nothing */
      list_mode = 1;
    } else if (strcmp(a, "--install") == 0 && i + 1 < argc) {
      install_dir = argv[++i];
    } else if (strncmp(a, "--install=", 10) == 0) {
      install_dir = a + 10;
    } else if (strcmp(a, "--component") == 0 && i + 1 < argc) {
      component_arg = argv[++i];
    } else if (strcmp(a, "--config") == 0 && i + 1 < argc) {
      i++;
    } else if (strcmp(a, "-P") == 0 && i + 1 < argc) {
      script_arg = argv[++i];
    } else if (strncmp(a, "-P", 2) == 0 && a[2]) {
      script_arg = a + 2;
    } else if (strcmp(a, "-Wno-dev") == 0 || strcmp(a, "--no-warn-unused-cli") == 0) {
      /* accept silently: compat flag */
    } else if (strcmp(a, "--version") == 0 || strcmp(a, "-version") == 0) {
      printf("cfake 0.1 (drop-in cmake replacement; C + Lua)\n"
             "generated Makefiles never call back into cfake\n");
      return 0;
    } else if (strcmp(a, "--help") == 0 || strcmp(a, "-h") == 0) {
      printf("usage: cfake [options] [source-dir]\n"
             "  -D<name>[=value]     cmake cache definition (all -DCMAKE_* accepted)\n"
             "  -S <src>  -B <build> source and build dirs\n"
             "  --prefix=<dir>       alias for -DCMAKE_INSTALL_PREFIX (default /usr/local)\n"
             "  -Wno-dev             accepted, ignored\n"
             "  --list-vars, -L      list all config knobs (NAME TYPE VALUE KIND DOC), write no files\n"
             "  -P <script>          run script file (cmake -P mode), no build files written\n"
             "env: CC CXX HOSTCC HOSTCXX CPPFLAGS CFLAGS CXXFLAGS LDFLAGS\n"
             "     CROSS_COMPILE AR RANLIB STRIP PKG_CONFIG PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR\n"
             "writes: <build>/config.mak and <build>/Makefile (standalone, no cfake callback)\n");
      return 0;
    } else if (a[0] == '-') {
      /* Unknown flag: accept for compat, warn once. Covers -G, --trace, etc. */
      if (!((strcmp(a, "-G") == 0 || strcmp(a, "--generator") == 0) && i + 1 < argc))
        fprintf(stderr, "cfake: warning: ignoring unknown option '%s'\n", a);
      if ((strcmp(a, "-G") == 0 || strcmp(a, "--generator") == 0) && i + 1 < argc) i++;
    } else if (!srcdir_arg) {
      srcdir_arg = a;
    } else if (!builddir_arg) {
      builddir_arg = a;
    } else {
      fprintf(stderr, "cfake: warning: ignoring extra argument '%s'\n", a);
    }
  }
  if (install_dir) {
    char icmd[8192];
    char ibuf[4096];
    const char *idir = abspath(install_dir, ibuf, sizeof ibuf);
    if (prefix_arg && component_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= REPL_INSTALL_ONLY=1 REPL_COMPONENT='%s' prefix='%s'", idir, component_arg, prefix_arg);
    else if (prefix_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= REPL_INSTALL_ONLY=1 prefix='%s'", idir, prefix_arg);
    else if (component_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= REPL_INSTALL_ONLY=1 REPL_COMPONENT='%s'", idir, component_arg);
    else snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= REPL_INSTALL_ONLY=1", idir);
    int irc = system(icmd);
    return irc == 0 ? 0 : 1;
  }
  const char *srcdir = abspath(srcdir_arg ? srcdir_arg : ".", buf_a, sizeof buf_a);
  char bbuf[4096];
  const char *builddir = abspath(builddir_arg ? builddir_arg : ".", bbuf, sizeof bbuf);
  (void)dir_exists;
  char sbuf[4096];
  const char *scriptfile = NULL;
  if (script_arg) {
    scriptfile = abspath(script_arg, sbuf, sizeof sbuf);
    if (access(scriptfile, 0) != 0) {
      fprintf(stderr, "cfake: error: script file not found '%s'\n", scriptfile);
      return 1;
    }
  } else {
    char check[4400]; snprintf(check, sizeof check, "%s/CMakeLists.txt", srcdir);
    if (access(check, 0) != 0) {
      fprintf(stderr, "cfake: error: no CMakeLists.txt in source dir '%s'\n", srcdir);
      return 1;
    }
  }
  /* prefix from --prefix beats -D default; pass as override define */
  Toolchain *tc = toolchain_from_env(builddir);
  int rc = run_cmake(tc, srcdir, builddir, defines, ndef, prefix_arg, argv[0], list_mode, scriptfile);
  toolchain_free(tc);
  return rc;
}
