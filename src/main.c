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
#include "version.h"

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
/* cpack mode: cfake cpack [-C <builddir>] [-G <generator>] [builddir]
   Reads CPackConfig.cmake from the build dir, runs `make install`
   into a staging prefix, then tars/zips it. A cpack symlink to this
   binary behaves the same (argv[0] basename "cpack"). */
static int run_cpack_mode(const char *builddir_arg, const char *gen_arg) {
  char bdir[4096];
  const char *bd = abspath(builddir_arg && *builddir_arg ? builddir_arg : ".", bdir, sizeof bdir);
  char cfg[4400];
  snprintf(cfg, sizeof cfg, "%s/CPackConfig.cmake", bd);
  if (access(cfg, 4) != 0) {
    fprintf(stderr, "CPack Error: no CPackConfig.cmake in '%s' (run cmake first)\n", bd);
    return 1;
  }
  /* Parse the few vars we need: generator, package name/version, prefix. */
  char gen[256] = "";
  char pkgname[256] = "";
  char pkgver[256] = "";
  char prefix[2048] = "";
  FILE *f = fopen(cfg, "r");
  if (f) {
    char line[4096];
    while (fgets(line, sizeof line, f)) {
      char *eq = strstr(line, "set(CPACK_GENERATOR \"");
      if (eq) sscanf(eq + strlen("set(CPACK_GENERATOR \""), "%255[^\"]", gen);
      eq = strstr(line, "set(CPACK_PACKAGE_NAME \"");
      if (eq) sscanf(eq + strlen("set(CPACK_PACKAGE_NAME \""), "%255[^\"]", pkgname);
      eq = strstr(line, "set(CPACK_PACKAGE_VERSION \"");
      if (eq && !strstr(line, "CPACK_PACKAGE_VERSION_MAJOR")) sscanf(eq + strlen("set(CPACK_PACKAGE_VERSION \""), "%255[^\"]", pkgver);
      eq = strstr(line, "set(CPACK_INSTALL_PREFIX \"");
      if (eq) sscanf(eq + strlen("set(CPACK_INSTALL_PREFIX \""), "%2047[^\"]", prefix);
    }
    fclose(f);
  }
  if (gen_arg && *gen_arg) snprintf(gen, sizeof gen, "%s", gen_arg);
  if (!*gen) snprintf(gen, sizeof gen, "TGZ");
  if (!*pkgname) snprintf(pkgname, sizeof pkgname, "package");
  if (!*pkgver) snprintf(pkgver, sizeof pkgver, "1.0.0");
  if (!*prefix) snprintf(prefix, sizeof prefix, "/usr/local");
  char stage[4400];
  snprintf(stage, sizeof stage, "%s/_CPack_Packages/stage", bd);
  char cmd[16384];
  snprintf(cmd, sizeof cmd, "make -C '%s' install DESTDIR='%s' > /dev/null", bd, stage);
  fprintf(stderr, "CPack: Create package using %s\n", gen);
  fprintf(stderr, "CPack: - Installing into %s\n", stage);
  int rc = system(cmd);
  if (rc != 0) { fprintf(stderr, "CPack Error: install failed\n"); return 1; }
  /* staging prefix: DESTDIR + prefix. Tar from DESTDIR so paths are prefix-relative. */
  char destdir[4400];
  snprintf(destdir, sizeof destdir, "%s%s", stage, prefix[0] == '/' ? prefix : "");
  /* Fall back: if DESTDIR install placed files directly, use stage. */
  char outname[1024];
  if (strstr(gen, "DEB") || strstr(gen, "RPM") || strstr(gen, "ZIP") || strstr(gen, "7Z")) {
    /* Unsupported generators: produce a tarball anyway with a note,
       matching the sabotage recipe need (files exist for install). */
    fprintf(stderr, "CPack: generator %s not supported by cfake, producing TGZ instead\n", gen);
    snprintf(gen, sizeof gen, "TGZ");
  }
  snprintf(outname, sizeof outname, "%s-%s-Linux.tar.gz", pkgname, pkgver);
  char tarcmd[16384];
  const char *srcdir_tar = (access(destdir, 0) == 0) ? destdir : stage;
  snprintf(tarcmd, sizeof tarcmd, "tar -czf '%s/%s' -C '%s' .", bd, outname, srcdir_tar);
  rc = system(tarcmd);
  if (rc != 0) { fprintf(stderr, "CPack Error: tar failed\n"); return 1; }
  fprintf(stderr, "CPack: - package: %s/%s\n", bd, outname);
  return 0;
}

int main(int argc, char **argv) {
  pin_main_cpu();
  /* cpack via argv[0] basename or explicit subcommand. */
  {
    const char *a0 = argv[0] ? argv[0] : "";
    const char *bn = strrchr(a0, '/');
    bn = bn ? bn + 1 : a0;
    if (strcmp(bn, "cpack") == 0) {
      const char *bd = NULL, *gg = NULL;
      for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-C") == 0 && i + 1 < argc) bd = argv[++i];
        else if (strcmp(argv[i], "-G") == 0 && i + 1 < argc) gg = argv[++i];
        else if (argv[i][0] != '-') bd = argv[i];
      }
      return run_cpack_mode(bd, gg);
    }
    if (argc > 1 && strcmp(argv[1], "cpack") == 0) {
      const char *bd = NULL, *gg = NULL;
      for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "-C") == 0 && i + 1 < argc) bd = argv[++i];
        else if (strcmp(argv[i], "-G") == 0 && i + 1 < argc) gg = argv[++i];
        else if (argv[i][0] != '-') bd = argv[i];
      }
      return run_cpack_mode(bd, gg);
    }
  }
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
      printf("cfake " CFAKE_VERSION_FULL " (drop-in cmake replacement; C + Lua)\n"
             "generated Makefiles never call back into cfake\n");
      return 0;
    } else if (strcmp(a, "--help") == 0 || strcmp(a, "-h") == 0) {
      printf("cfake " CFAKE_VERSION_FULL " -- usage: cfake [options] [source-dir]\n"
             "  -D<name>[=value]     cmake cache definition (all -DCMAKE_* accepted)\n"
             "  -S <src>  -B <build> source and build dirs\n"
             "  --prefix=<dir>       alias for -DCMAKE_INSTALL_PREFIX (default /usr/local)\n"
             "  -Wno-dev             accepted, ignored\n"
             "  --list-vars, -L      list all config knobs (NAME TYPE VALUE KIND DOC), write no files\n"
             "  -P <script>          run script file (cmake -P mode), no build files written\n"
             "env: CC CXX HOSTCC HOSTCXX CPPFLAGS CFLAGS CXXFLAGS LDFLAGS\n"
             "     CROSS_COMPILE AR RANLIB STRIP PKG_CONFIG PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR\n"
             "writes: <build>/config.mak and <build>/Makefile (standalone, no cfake callback)\n"
             "cfake knobs (env vars; ALLOW_NETWORK and FIND_BASIC also via -D):\n"
             "  CFAKE_ALLOW_NETWORK=ON   permit network downloads (also -DCFAKE_ALLOW_NETWORK=ON)\n"
             "  CFAKE_FIND_BASIC=ON      fast package search (also -DCFAKE_FIND_BASIC=ON)\n"
             "  CFAKE_SHARE=<dir>        module dir (else <exe>/../share/cfake)\n"
             "  CFAKE_JOBS=<n>           probe parallelism\n"
             "  CFAKE_VERBOSE=1          verbose compiler probes\n"
             "  CFAKE_PIN_CPU=<n|off>    pin whole process tree to CPU n, off clears mask\n"
             "  CFAKE_TH_THRESHOLD=<n>   thread-list splice threshold (default 16)\n"
             "  CFAKE_GC_PAUSE=<n>       Lua incremental GC pause (default 110)\n"
             "  CFAKE_GC_STEPMUL=<n>     Lua incremental GC step multiplier (default 140)\n"
             "  CFAKE_PROFILE=1          timing profile to stderr\n"
             "  CFAKE_TRANSPILE=0        disable cmake-to-Lua transpiler\n"
             "  CFAKE_TRACE_TARGETS=1    target/module tracing (also CFAKE_TRACE_ALL_TARGETS)\n"
             "  CFAKE_DEBUG_PARSE=1      parse-tree dumps; also CFAKE_DEBUG_TARGETS,\n"
             "  CFAKE_DEBUG_DIRCHECK, CFAKE_DEBUG_INSTALL, CFAKE_DEBUG_SCOPES,\n"
             "  CFAKE_DEBUG_TRANSPILE, CFAKE_DEBUG_DEPOPT, CFAKE_DEBUG_CPAARG\n");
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
    if (prefix_arg && component_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= CFAKE_INSTALL_ONLY=1 CFAKE_COMPONENT='%s' prefix='%s'", idir, component_arg, prefix_arg);
    else if (prefix_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= CFAKE_INSTALL_ONLY=1 prefix='%s'", idir, prefix_arg);
    else if (component_arg) snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= CFAKE_INSTALL_ONLY=1 CFAKE_COMPONENT='%s'", idir, component_arg);
    else snprintf(icmd, sizeof icmd, "make -C '%s' install POST_STAMPS= CFAKE_INSTALL_ONLY=1", idir);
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
