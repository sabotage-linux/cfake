#define _GNU_SOURCE 1
#define _POSIX_C_SOURCE 200809L
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <errno.h>
#include <ctype.h>
#include "probe.h"

static char *xstrdup(const char *s) { if (!s) s = ""; void *p = malloc(strlen(s) + 1); strcpy(p, s); return p; }
static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v ? v : d; }
static void mkdir_p(const char *path) {
  char buf[1024]; size_t n = strlen(path); if (n >= sizeof buf) return;
  memcpy(buf, path, n + 1);
  for (size_t i = 1; i < n; i++) if (buf[i] == '/') { buf[i] = 0; mkdir(buf, 0755); buf[i] = '/'; }
  mkdir(buf, 0755);
}
static int tool_exists(const char *name) {
  if (strchr(name, '/')) return access(name, X_OK) == 0;
  const char *path = getenv("PATH"); if (!path) return 0;
  char buf[1024]; const char *p = path;
  while (1) { const char *c = strchr(p, ':'); size_t len = c ? (size_t)(c - p) : strlen(p);
    if (len + 1 + strlen(name) < sizeof buf) { memcpy(buf, p, len); buf[len] = '/'; strcpy(buf + len + 1, name);
      if (access(buf, X_OK) == 0) return 1; }
    if (!c) break; p = c + 1; }
  return 0;
}
static char *with_cross(const char *cross, const char *tool) {
  char *r = malloc(strlen(cross) + strlen(tool) + 1); strcpy(r, cross); strcat(r, tool); return r;
}

static int macro_defined(const char *dump, const char *name) {
  if (!dump || !name) return 0;
  const char *p = dump;
  size_t nlen = strlen(name);
  while ((p = strstr(p, "#define ")) != NULL) {
    p += 8;
    if (strncmp(p, name, nlen) == 0) {
      char c = p[nlen];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\0' || c == '(') return 1;
      /* function-like spelling without paren in dump is still a definition */
      if (c == '\r' || c == '\n') return 1;
    }
    p += nlen;
  }
  return 0;
}
static int any_macro_defined(const char *dump, const char *const *names) {
  for (int i = 0; names && names[i]; i++) if (macro_defined(dump, names[i])) return 1;
  return 0;
}
static void set_if_null(char **dst, const char *value) {
  if (!*dst) *dst = xstrdup(value ? value : "");
}
/* Keep only the predefined-macro lines named by the platform rules, for
   config.mak debugging. The full -dM dump stays out of config.mak. */
static char *filter_macro_dump(const char *dump) {
  static const char *const keys[] = {
    "__linux__","__ANDROID__","__APPLE__","__MACH__","__CYGWIN__","__MINGW32__","__MINGW64__",
    "__MSYS__","__DragonFly__","__FreeBSD__","__NetBSD__","__OpenBSD__","__sun","__sun__",
    "__hpux","__hpux__","__osf__","__GNU__","__unix__","__unix","_WIN32","__HAIKU__","__QNX__",
    "__eCos","__os2__","__DOS__",
    "__x86_64__","__x86_64","__i386__","__i386","__aarch64__","__aarch64","__arm__","__arm",
    "__riscv","__powerpc__","__powerpc64__","__PPC__","__PPC64__","__mips__","__mips",
    "__s390__","__s390x__","__sparc__","__sparc","__alpha__","__ia64__","__hppa__",
    "__loongarch__","__loongarch_lp64","__ILP32__","__LP64__","_LP64",
    NULL
  };
  if (!dump) return xstrdup("");
  char *out = malloc(strlen(dump) + 1); out[0] = 0;
  const char *p = dump;
  while (*p) {
    const char *eol = strchr(p, '\n');
    size_t len = eol ? (size_t)(eol - p + 1) : strlen(p);
    int keep = 0;
    for (int i = 0; keys[i]; i++) {
      char pat[160]; snprintf(pat, sizeof pat, "#define %s", keys[i]);
      if (strncmp(p, pat, strlen(pat)) == 0) { keep = 1; break; }
    }
    if (keep) { strncat(out, p, len); }
    if (!eol) break;
    p = eol + 1;
  }
  return out;
}
char *compiler_dumpmachine(const char *compiler) {
  if (!compiler || !*compiler) return NULL;
  char cmd[8192];
  /* -dumpmachine is the compiler reporting its own target triplet. It is
     deliberately not uname: uname describes the machine running this
     process, which is exactly the wrong answer while cross-compiling.
     The full compiler text runs here (ccache, wrappers, flag prefixes):
     only the real compiler understands -dumpmachine. */
  snprintf(cmd, sizeof cmd, "%s -dumpmachine 2>/dev/null", compiler);
  char *line = NULL;
  FILE *f = popen(cmd, "r");
  if (f) {
    char buf[512] = "";
    if (fgets(buf, sizeof buf, f)) {
      buf[strcspn(buf, "\r\n")] = 0;
      if (buf[0]) line = xstrdup(buf);
    }
    pclose(f);
  }
  return line;
}
char *compiler_predefined_macros(const char *compiler, const char *cppflags, const char *cflags) {
  if (!compiler || !*compiler) return NULL;
  /* $CC $CPPFLAGS $CFLAGS -dM -E - </dev/null : the compiler prints the
     macros it predefines FOR ITS TARGET. User flags are included for the
     target compiler because -m32/-march/--target style flags change the
     answer; host compiler is probed with empty flags by the caller. */
  char cmd[8192];
  snprintf(cmd, sizeof cmd, "%s %s %s -dM -E - </dev/null 2>/dev/null",
           compiler, cppflags ? cppflags : "", cflags ? cflags : "");
  FILE *f = popen(cmd, "r");
  if (!f) return NULL;
  size_t cap = 1 << 16, len = 0;
  char *buf = malloc(cap);
  size_t n;
  while ((n = fread(buf + len, 1, cap - len - 1, f)) > 0) {
    len += n;
    if (len + 4096 >= cap) { cap *= 2; buf = realloc(buf, cap); }
  }
  pclose(f);
  buf[len] = 0;
  return buf;
}
void derive_platform_from_macros(const char *dump, char **system_name, char **processor) {
  static const char *const linux_mk[] = {"__linux__", NULL};
  static const char *const android[] = {"__ANDROID__", NULL};
  static const char *const apple[] = {"__APPLE__", NULL};
  static const char *const cygwin[] = {"__CYGWIN__", NULL};
  static const char *const mingw[] = {"__MINGW32__", "__MINGW64__", NULL};
  static const char *const msys[] = {"__MSYS__", NULL};
  static const char *const dragonfly[] = {"__DragonFly__", NULL};
  static const char *const freebsd[] = {"__FreeBSD__", NULL};
  static const char *const netbsd[] = {"__NetBSD__", NULL};
  static const char *const openbsd[] = {"__OpenBSD__", NULL};
  static const char *const sun[] = {"__sun__", "__sun", NULL};
  static const char *const hpux[] = {"__hpux__", "__hpux", NULL};
  static const char *const osf[] = {"__osf__", NULL};
  static const char *const gnu[] = {"__GNU__", NULL};
  static const char *const haiku[] = {"__HAIKU__", NULL};
  static const char *const qnx[] = {"__QNX__", "__QNXNTO__", NULL};
  static const char *const ecos[] = {"__ECOS", NULL};
  static const char *const os2[] = {"__OS2__", NULL};
  static const char *const dos[] = {"__MSDOS__", "__DOS__", NULL};
  static const char *const unix_mk[] = {"__unix__", "__unix", NULL};
  static const char *const win32[] = {"_WIN32", NULL};

  if (!system_name || !processor) return;
  if (!*system_name) {
    /* Order matters: more specific environments first. Android also defines
       __linux__; MinGW/Cygwin also define _WIN32/__unix__ on some compilers. */
    if (any_macro_defined(dump, android)) *system_name = xstrdup("Android");
    else if (any_macro_defined(dump, cygwin)) *system_name = xstrdup("CYGWIN");
    else if (any_macro_defined(dump, msys)) *system_name = xstrdup("MSYS");
    else if (any_macro_defined(dump, mingw)) *system_name = xstrdup("Windows");
    else if (any_macro_defined(dump, win32)) *system_name = xstrdup("Windows");
    else if (any_macro_defined(dump, apple)) *system_name = xstrdup("Darwin");
    else if (any_macro_defined(dump, dragonfly)) *system_name = xstrdup("DragonFly");
    else if (any_macro_defined(dump, freebsd)) *system_name = xstrdup("FreeBSD");
    else if (any_macro_defined(dump, netbsd)) *system_name = xstrdup("NetBSD");
    else if (any_macro_defined(dump, openbsd)) *system_name = xstrdup("OpenBSD");
    else if (any_macro_defined(dump, gnu)) *system_name = xstrdup("GNU");
    else if (any_macro_defined(dump, linux_mk)) *system_name = xstrdup("Linux");
    else if (any_macro_defined(dump, sun)) *system_name = xstrdup("SunOS");
    else if (any_macro_defined(dump, hpux)) *system_name = xstrdup("HP-UX");
    else if (any_macro_defined(dump, osf)) *system_name = xstrdup("OSF1");
    else if (any_macro_defined(dump, haiku)) *system_name = xstrdup("Haiku");
    else if (any_macro_defined(dump, qnx)) *system_name = xstrdup("QNX");
    else if (any_macro_defined(dump, ecos)) *system_name = xstrdup("eCos");
    else if (any_macro_defined(dump, os2)) *system_name = xstrdup("OS2");
    else if (any_macro_defined(dump, dos)) *system_name = xstrdup("DOS");
    else if (any_macro_defined(dump, unix_mk)) *system_name = xstrdup("Generic");
    else *system_name = xstrdup("Generic");
  }
  if (!*processor) {
    static const char *const x86_64[] = {"__x86_64__", "__x86_64", "__amd64__", "__amd64", NULL};
    static const char *const i386[] = {"__i386__", "__i386", "__i486__", "__i586__", "__i686__", NULL};
    static const char *const aarch64[] = {"__aarch64__", "__aarch64", NULL};
    static const char *const arm[] = {"__arm__", "__arm", NULL};
    static const char *const riscv64[] = {"__riscv", "__LP64__", NULL};
    static const char *const ppc64[] = {"__powerpc64__", "__PPC64__", NULL};
    static const char *const ppc[] = {"__powerpc__", "__PPC__", NULL};
    static const char *const mips64[] = {"__mips64__", "__mips64", NULL};
    static const char *const mips[] = {"__mips__", "__mips", NULL};
    static const char *const s390x[] = {"__s390x__", NULL};
    static const char *const s390[] = {"__s390__", NULL};
    static const char *const sparc64[] = {"__sparc64__", "__sparcv9", NULL};
    static const char *const sparc[] = {"__sparc__", "__sparc", NULL};
    static const char *const alpha[] = {"__alpha__", NULL};
    static const char *const ia64[] = {"__ia64__", NULL};
    static const char *const hppa[] = {"__hppa__", NULL};
    static const char *const loong[] = {"__loongarch__", NULL};

    /* riscv needs the width test before generic rv detection */
    int is_riscv = macro_defined(dump, "__riscv");
    if (any_macro_defined(dump, x86_64)) *processor = xstrdup("x86_64");
    else if (any_macro_defined(dump, aarch64)) *processor = xstrdup("aarch64");
    else if (is_riscv && macro_defined(dump, "__riscv_xlen")) {
      /* __riscv_xlen value is emitted as a macro; presence alone is not width.
         Fall through to dumpmachine refinement in toolchain_from_env. */
      *processor = xstrdup("riscv64");
    } else if (is_riscv) *processor = xstrdup("riscv64");
    else if (any_macro_defined(dump, ppc64)) *processor = xstrdup("ppc64");
    else if (any_macro_defined(dump, ppc)) *processor = xstrdup("powerpc");
    else if (any_macro_defined(dump, loong)) *processor = xstrdup("loongarch64");
    else if (any_macro_defined(dump, s390x)) *processor = xstrdup("s390x");
    else if (any_macro_defined(dump, s390)) *processor = xstrdup("s390");
    else if (any_macro_defined(dump, mips64)) *processor = xstrdup("mips64");
    else if (any_macro_defined(dump, mips)) *processor = xstrdup("mips");
    else if (any_macro_defined(dump, sparc64)) *processor = xstrdup("sparc64");
    else if (any_macro_defined(dump, sparc)) *processor = xstrdup("sparc");
    else if (any_macro_defined(dump, alpha)) *processor = xstrdup("alpha");
    else if (any_macro_defined(dump, ia64)) *processor = xstrdup("ia64");
    else if (any_macro_defined(dump, hppa)) *processor = xstrdup("hppa");
    else if (any_macro_defined(dump, arm)) *processor = xstrdup("arm");
    else if (any_macro_defined(dump, i386)) *processor = xstrdup("i386");
    else *processor = xstrdup("unknown");
  }
}
static void refine_processor_from_triplet(char **processor, const char *triplet) {
  if (!processor || !*processor || !triplet || !*triplet) return;
  /* Macros answer most shapes; the compiler's own triplet is the tie-breaker
     for families macros cannot separate afterwards (riscv32/64, arm variants,
     the exact ppc spelling). This is still compiler-reported target text. */
  char first[128] = "";
  const char *dash = strchr(triplet, '-');
  size_t n = dash ? (size_t)(dash - triplet) : strlen(triplet);
  if (n >= sizeof first) n = sizeof first - 1;
  memcpy(first, triplet, n); first[n] = 0;
  if (strcmp(*processor, "unknown") == 0 && first[0]) {
    free(*processor); *processor = xstrdup(first);
  } else if (strcmp(*processor, "riscv64") == 0 && strstr(triplet, "riscv32")) {
    free(*processor); *processor = xstrdup("riscv32");
  }
}
static void derive_one_platform(char *compiler, const char *cppflags, const char *cflags,
                                char **name_out, char **proc_out, char **trip_out, char **macros_out) {
  char *dump = compiler_predefined_macros(compiler, cppflags, cflags);
  char *trip = compiler_dumpmachine(compiler);
  char *name = NULL, *proc = NULL;
  derive_platform_from_macros(dump, &name, &proc);
  refine_processor_from_triplet(&proc, trip);
  if (macros_out) *macros_out = filter_macro_dump(dump);
  free(dump);
  *name_out = name;
  *proc_out = proc;
  *trip_out = trip;
}

Toolchain *toolchain_from_env(const char *build_dir) {
  Toolchain *tc = calloc(1, sizeof *tc);
  tc->cc = xstrdup(env_or("CC", "cc"));
  tc->cxx = xstrdup(env_or("CXX", "c++"));
  tc->hostcc = xstrdup(env_or("HOSTCC", tc->cc));
  tc->hostcxx = xstrdup(env_or("HOSTCXX", tc->cxx));
  tc->cppflags = xstrdup(env_or("CPPFLAGS", ""));
  tc->cflags = xstrdup(env_or("CFLAGS", ""));
  tc->cxxflags = xstrdup(env_or("CXXFLAGS", ""));
  tc->ldflags = xstrdup(env_or("LDFLAGS", ""));
  tc->cross_compile = xstrdup(env_or("CROSS_COMPILE", ""));
  tc->build_dir = xstrdup(build_dir);
  char pd[1200]; snprintf(pd, sizeof pd, "%s/CMakeFiles/probes", build_dir); tc->probe_dir = xstrdup(pd);
  mkdir_p(tc->probe_dir);
  const char *x = tc->cross_compile;
  tc->ar = xstrdup(env_or("AR", x[0] ? with_cross(x, "ar") : "ar"));
  tc->ranlib = xstrdup(env_or("RANLIB", x[0] ? with_cross(x, "ranlib") : "ranlib"));
  tc->strip = xstrdup(env_or("STRIP", x[0] ? with_cross(x, "strip") : "strip"));
  tc->ld_tool = xstrdup(env_or("LD", x[0] ? with_cross(x, "ld") : "ld"));
  tc->nm_tool = xstrdup(env_or("NM", x[0] ? with_cross(x, "nm") : "nm"));
  tc->objcopy = xstrdup(env_or("OBJCOPY", x[0] ? with_cross(x, "objcopy") : "objcopy"));
  /* Target platform from CC's predefined macros (+ its -dumpmachine);
     host platform the same way from HOSTCC with no target flags. */
  derive_one_platform(tc->cc, tc->cppflags, tc->cflags,
                      &tc->target_name, &tc->target_processor, &tc->target_triplet, &tc->target_macros);
  derive_one_platform(tc->hostcc, "", "",
                      &tc->host_name, &tc->host_processor, &tc->host_triplet, &tc->host_macros);
  set_if_null(&tc->target_name, "Generic");
  set_if_null(&tc->target_processor, "unknown");
  set_if_null(&tc->host_name, "Generic");
  set_if_null(&tc->host_processor, "unknown");
  /* pkg-config precedence: CMake PKG_CONFIG_EXECUTABLE (applied later by
     the engine), else $PKG_CONFIG, else pkg-config from PATH if available. */
  const char *pc = getenv("PKG_CONFIG");
  if (!pc || !*pc) pc = tool_exists("pkg-config") ? "pkg-config" : "";
  tc->pkg_config = xstrdup(pc);
  tc->pkg_config_override = NULL;
  tc->verbose = getenv("CFAKE_VERBOSE") != NULL;
  return tc;
}
void toolchain_free(Toolchain *tc) {
  if (!tc) return;
  free(tc->cc); free(tc->cxx); free(tc->hostcc); free(tc->hostcxx); free(tc->cppflags);
  free(tc->cflags); free(tc->cxxflags); free(tc->ldflags); free(tc->cross_compile);
  free(tc->ar); free(tc->ranlib); free(tc->strip); free(tc->ld_tool); free(tc->nm_tool);
  free(tc->objcopy); free(tc->pkg_config); free(tc->pkg_config_override); free(tc->target_name); free(tc->target_processor); free(tc->target_triplet); free(tc->target_macros); free(tc->host_name); free(tc->host_processor); free(tc->host_triplet); free(tc->host_macros); free(tc->build_dir); free(tc->probe_dir); free(tc);
}
static void probe_log_append(Toolchain *tc, const char *tag, const char *cmdline, const char *out, const char *err) {
  if (!tc || !tc->build_dir) return;
  char path[1400]; snprintf(path, sizeof path, "%s/config.log", tc->build_dir);
  FILE *f = fopen(path, "a");
  if (!f) return;
  fprintf(f, "\n===== %s =====\n", tag ? tag : "probe");
  if (cmdline) fprintf(f, "command: %s\n", cmdline);
  if (out && *out) fprintf(f, "stdout:\n%s\n", out);
  if (err && *err) fprintf(f, "stderr:\n%s\n", err);
  fclose(f);
}
int is_cross(Toolchain *tc) {
  if (tc->cross_compile && tc->cross_compile[0]) return 1;
  if (tc->target_triplet && tc->target_triplet[0] &&
      tc->host_triplet && tc->host_triplet[0] &&
      strcmp(tc->target_triplet, tc->host_triplet) != 0) return 1;
  if (tc->target_name && tc->host_name &&
      (strcmp(tc->target_name, tc->host_name) != 0 ||
       (tc->target_processor && tc->host_processor &&
        strcmp(tc->target_processor, tc->host_processor) != 0))) return 1;
  return 0;
}
/* run shell-less via /bin/sh -c with a built command line. CC may hold spaces. */
static int run_shell(const char *cmd, char **out, size_t outsz) {
  if (out) {
    /* capture via temp file + system(): no pipe/fd interaction with the
       host process (Lua, probes) at all. */
    char tmpl[] = "/tmp/cfake-cap-XXXXXX";
    int fd = mkstemp(tmpl);
    if (fd < 0) return -1;
    char full[9216];
    /* stdout -> temp file; stderr passes through so pkg-config/probe
       diagnostics stay visible (probe compiles add their own 2>/dev/null). */
    snprintf(full, sizeof full, "%s > %s", cmd, tmpl);
    int st = system(full);
    close(fd);
    FILE *f = fopen(tmpl, "r");
    size_t tot = 0;
    if (f) { tot = fread(*out, 1, outsz - 1, f); fclose(f); }
    (*out)[tot] = 0;
    unlink(tmpl);
    if (WIFEXITED(st)) return WEXITSTATUS(st);
    return -1;
  }
  int st = 0;
  pid_t pid = fork();
  if (pid == 0) { execl("/bin/sh", "sh", "-c", cmd, (char *)0); _exit(127); }
  waitpid(pid, &st, 0);
  if (WIFEXITED(st)) return WEXITSTATUS(st);
  return -1;
}
static char *src_name(int is_cxx) { return is_cxx ? "probe.cpp" : "probe.c"; }
static int ci_contains(const char *hay, const char *needle) {
  if (!hay || !needle) return 0;
  size_t nl = strlen(needle);
  if (!nl) return 1;
  for (const char *p = hay; *p; p++) {
    size_t i = 0;
    while (i < nl && p[i] && tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) i++;
    if (i == nl) return 1;
  }
  return 0;
}
/* Match CMakeCheckCompilerFlagCommonPatterns and the per-language
   common patterns in CheckFlagCommonConfig: some compilers exit 0 on
   unknown flags with only a diagnostic on stdout/stderr. */
static int flag_output_bad(const char *out, int is_cxx) {
  if (!out || !*out) return 0;
  if (ci_contains(out, "unrecognized") && ci_contains(out, "option")) return 1;
  if (ci_contains(out, "unrecognised") && ci_contains(out, "option")) return 1;
  if (ci_contains(out, "switch") && ci_contains(out, "is no longer supported")) return 1;
  if (ci_contains(out, "unknown") && ci_contains(out, "option")) return 1;
  if (ci_contains(out, "optimization flag") && ci_contains(out, "not supported")) return 1;
  if (ci_contains(out, "unknown argument ignored")) return 1;
  if (ci_contains(out, "ignoring unknown option")) return 1;
  if (ci_contains(out, "warning d9002")) return 1;
  if (ci_contains(out, "invalid argument") && ci_contains(out, "option")) return 1;
  if (ci_contains(out, "ignoring option") && ci_contains(out, "argument")) return 1;
  if (ci_contains(out, "unknown switch")) return 1;
  if (ci_contains(out, "warning: option")) return 1;
  if (ci_contains(out, "warning: unknown flag")) return 1;
  if (ci_contains(out, "warning: illegal option")) return 1;
  if (ci_contains(out, "warning: invalid suboption")) return 1;
  if (ci_contains(out, "warning: invalid compiler option")) return 1;
  if (ci_contains(out, "command option") && ci_contains(out, "not recognized")) return 1;
  if (ci_contains(out, "option") && ci_contains(out, "is not recognized")) return 1;
  if (ci_contains(out, "not supported in this configuration. ignored")) return 1;
  if (ci_contains(out, "file with unknown suffix passed to linker")) return 1;
  if (ci_contains(out, "incorrect command line option")) return 1;
  if (ci_contains(out, "an invalid option") && ci_contains(out, "appears on the command line")) return 1;
  if (ci_contains(out, "option") && ci_contains(out, "not supported")) return 1;
  if (ci_contains(out, "valid for") && (ci_contains(out, "command-line option") || ci_contains(out, "command line option"))) {
    if (is_cxx) { if (ci_contains(out, "but not for c++") || ci_contains(out, "but not for cxx")) return 1; }
    else if (ci_contains(out, "but not for c")) return 1;
  }
  if (ci_contains(out, "-werror=") && ci_contains(out, "argument") && ci_contains(out, "not valid for")) {
    if (is_cxx) { if (ci_contains(out, "not valid for c++") || ci_contains(out, "not valid for cxx")) return 1; }
    else if (ci_contains(out, "not valid for c")) return 1;
  }
  return 0;
}
static int write_probe(Toolchain *tc, int is_cxx, const char *code) {
  char path[1400]; snprintf(path, sizeof path, "%s/%s", tc->probe_dir, src_name(is_cxx));
  FILE *f = fopen(path, "w"); if (!f) return -1; fputs(code, f); fclose(f); return 0;
}
static int do_probe_flag(Toolchain *tc, int is_cxx, const char *flag) {
  const char *code = is_cxx ? "int main() { return 0; }\n" : "int main(void) { return 0; }\n";
  if (write_probe(tc, is_cxx, code) < 0) return 0;
  char src[1400], out[1400], cmd[8192];
  snprintf(src, sizeof src, "%s/%s", tc->probe_dir, src_name(is_cxx));
  snprintf(out, sizeof out, "%s/probe.o", tc->probe_dir);
  const char *compiler = is_cxx ? tc->cxx : tc->cc;
  const char *flags = is_cxx ? tc->cxxflags : tc->cflags;
  snprintf(cmd, sizeof cmd, "%s %s %s %s -c \"%s\" -o \"%s\" -O0 -g0",
    compiler, tc->cppflags, flags, flag ? flag : "", src, out);
  if (tc->verbose) fprintf(stderr, "[probe-flag] %s\n", cmd);
  char full[9216];
  snprintf(full, sizeof full, "{ %s ; } 2>&1", cmd);
  char *ob = malloc(65536);
  if (!ob) return 0;
  int rc = run_shell(full, &ob, 65536);
  probe_log_append(tc, "flag", cmd, ob, NULL);
  int ok = (rc == 0 && !flag_output_bad(ob, is_cxx));
  free(ob);
  return ok;
}
static int do_probe(Toolchain *tc, int is_cxx, const char *code, const char *extra, int link_it, const char *outname) {
  if (write_probe(tc, is_cxx, code) < 0) return 0;
  char src[1400], out[1400], cmd[8192];
  snprintf(src, sizeof src, "%s/%s", tc->probe_dir, src_name(is_cxx));
  snprintf(out, sizeof out, "%s/%s", tc->probe_dir, outname ? outname : "probe.o");
  const char *compiler = is_cxx ? tc->cxx : tc->cc;
  const char *flags = is_cxx ? tc->cxxflags : tc->cflags;
  /* -O0 last: user -O2/-Os must not optimize a probe reference away
     (dead-code elimination would fake a successful link). */
  if (link_it)
    /* libraries AFTER the source object: ld resolves left-to-right */
    snprintf(cmd, sizeof cmd, "%s %s %s \"%s\" -o \"%s\" %s %s -O0 -g0",
      compiler, tc->cppflags, flags, src, out, tc->ldflags, extra ? extra : "");
  else
    snprintf(cmd, sizeof cmd, "%s %s %s %s -c \"%s\" -o \"%s\" -O0 -g0",
      compiler, tc->cppflags, flags, extra ? extra : "", src, out);
  if (tc->verbose) fprintf(stderr, "[probe] %s\n", cmd);
  /* compile checks are muted on the console; their command line, stdout
     and stderr go to builddir/config.log for debugging misdetections. */
  {
    char full[9216];
    char lg[1400]; snprintf(lg, sizeof lg, "%s/config.log", tc->build_dir ? tc->build_dir : ".");
    snprintf(full, sizeof full, "{ %s ; } >> %s 2>> %s", cmd, lg, lg);
    int rc = run_shell(full, NULL, 0);
    {
      char hdr[9216];
      snprintf(hdr, sizeof hdr, "\n===== probe %s =====\ncommand: %s\nrc: %d\n", link_it ? "link" : "compile", cmd, rc);
      FILE *f = fopen(lg, "a"); if (f) { fputs(hdr, f); fclose(f); }
    }
    return rc == 0;
  }
}
/* ---- parallel job pool ---- */
#include <signal.h>
#include <time.h>

struct Job {
  int id;
  int kind;
  pid_t pid;       /* 0 = not started yet */
  int state;       /* 0 queued, 1 running, 2 done */
  int rc;
  int is_cxx;
  int owned_by_ud; /* set by push_job; GC is the final free */
  char *cmd;       /* shell line to run (probes: rewritten in worker) */
  char *code;      /* probe source */
  char *extra;     /* extra flags / libs / flag text */
  char *workdir;   /* per-job probe dir */
  char *outpath;   /* stdout capture file */
  char *errpath;   /* stderr capture file */
  char *logpath;   /* builddir/config.log for compile-check logging */
  Job *next;
};

Toolchain *g_job_tc = NULL;
static Job *g_jobs_head = NULL, *g_jobs_tail = NULL;
static int g_job_seq = 0;
static int g_job_running_max = 0;
static int g_job_submitted = 0;
static int g_job_limit_cache = -1;
static int g_job_limit_locked = 0;

int job_limit(void) {
  if (g_job_limit_cache >= 0) return g_job_limit_cache;
  int n = 0;
  const char *e = getenv("CFAKE_JOBS");
  if (!e || !*e) e = getenv("MAKE_THREADS");
  if (e && *e) n = atoi(e);
  if (n <= 0) {
#ifdef _SC_NPROCESSORS_ONLN
    long c = sysconf(_SC_NPROCESSORS_ONLN);
    if (c > 0) n = (int)c;
#endif
  }
  if (n <= 0) n = 1;
  if (n > 16) n = 16;
  g_job_limit_cache = n;
  return n;
}
int job_id(Job *j) { return j ? j->id : 0; }
void job_set_owned(Job *j) { if (j) j->owned_by_ud = 1; }
int job_owned(Job *j) { return j ? j->owned_by_ud : 0; }
int job_done(Job *j) { return j && j->state == 2; }
int job_pending_count(void) {
  int n = 0;
  for (Job *j = g_jobs_head; j; j = j->next) if (j->state != 2) n++;
  return n;
}
int job_running_max(void) { return g_job_running_max; }
int job_submitted_count(void) { return g_job_submitted; }
static void job_enqueue(Job *j) {
  j->next = NULL;
  if (g_jobs_tail) g_jobs_tail->next = j; else g_jobs_head = j;
  g_jobs_tail = j;
}
static void job_unlink(Job *j) {
  Job *prev = NULL, *cur = g_jobs_head;
  while (cur) {
    if (cur == j) {
      if (prev) prev->next = cur->next; else g_jobs_head = cur->next;
      if (g_jobs_tail == cur) g_jobs_tail = prev;
      return;
    }
    prev = cur; cur = cur->next;
  }
}
static int job_running_count(void) {
  int n = 0;
  for (Job *j = g_jobs_head; j; j = j->next) if (j->state == 1) n++;
  return n;
}
static char *job_capture_path(Job *j, const char *suffix) {
  char buf[1024];
  snprintf(buf, sizeof buf, "%s/j%d%s", j->workdir ? j->workdir : ".", j->id, suffix);
  return xstrdup(buf);
}
static void job_start(Job *j, Toolchain *tc) {
  char src[1024], out[1024], cmd[8192];
  if ((j->kind == JOB_PROBE_COMPILE || j->kind == JOB_PROBE_LINK || j->kind == JOB_PROBE_FLAG) && tc) {
    mkdir_p(j->workdir);
    /* write probe source into the per-job dir */
    const char *sn = j->is_cxx ? "probe.cpp" : "probe.c";
    snprintf(src, sizeof src, "%s/%s", j->workdir, sn);
    FILE *f = fopen(src, "w");
    if (f) { fputs(j->code ? j->code : "", f); fclose(f); }
    const char *compiler = j->is_cxx ? tc->cxx : tc->cc;
    const char *flags = j->is_cxx ? tc->cxxflags : tc->cflags;
    const char *outname = (j->kind == JOB_PROBE_LINK) ? "probe_bin" : "probe.o";
    snprintf(out, sizeof out, "%s/%s", j->workdir, outname);
    if (j->kind == JOB_PROBE_LINK)
      snprintf(cmd, sizeof cmd, "%s %s %s \"%s\" -o \"%s\" %s %s -O0 -g0",
        compiler, tc->cppflags, flags, src, out, tc->ldflags, j->extra ? j->extra : "");
    else
      snprintf(cmd, sizeof cmd, "%s %s %s %s -c \"%s\" -o \"%s\" -O0 -g0",
        compiler, tc->cppflags, flags, j->extra ? j->extra : "", src, out);
    if (cmd[0]) { free(j->cmd); j->cmd = xstrdup(cmd); if (tc->verbose) fprintf(stderr, "[probe] %s\n", cmd); }
  }
  if (j->workdir) mkdir_p(j->workdir);
  /* fork the worker: stdout -> outpath, stderr -> errpath */
  pid_t pid = fork();
  if (pid == 0) {
    /* Probe children must not inherit a main-process pin. Clear
       the mask unless the user pinned with CFAKE_PIN_CPU (then the
       pin was explicit for the whole tree). */
    if (!getenv("CFAKE_PIN_CPU")) {
      cpu_set_t _all; CPU_ZERO(&_all);
      for (int _i = 0; _i < CPU_SETSIZE; _i++) CPU_SET(_i, &_all);
      sched_setaffinity(0, sizeof _all, &_all);
    }
    int ofd = open(j->outpath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    int efd = open(j->errpath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (ofd >= 0) { dup2(ofd, 1); close(ofd); }
    if (efd >= 0) { dup2(efd, 2); close(efd); }
    execl("/bin/sh", "sh", "-c", j->cmd ? j->cmd : "true", (char *)0);
    _exit(127);
  }
  j->pid = pid;
  j->state = 1;
  {
    int _r = 0;
    for (Job *_j = g_jobs_head; _j; _j = _j->next) if (_j->state == 1) _r++;
    if (_r > g_job_running_max) g_job_running_max = _r;
  }
}
static void job_harvest(void);
static void job_pump(Toolchain *tc) {
  /* reap finished children, mark done. Non-blocking. Loop so a burst of
     completions frees slots immediately. */
  job_harvest();
  /* start queued jobs while slots are free */
  int running = job_running_count();
  Toolchain *eff = tc ? tc : g_job_tc;
  for (Job *j = g_jobs_head; j && running < job_limit(); j = j->next) {
    if (j->state == 0) {
      int needs_tc = (j->kind == JOB_PROBE_COMPILE || j->kind == JOB_PROBE_LINK || j->kind == JOB_PROBE_FLAG);
      if (needs_tc && !eff) { /* cannot start yet; leave queued */ }
      else { job_start(j, eff); running++; }
    }
  }
}
static Job *job_new(Toolchain *tc, int kind) {
  g_job_submitted++;
  Job *j = calloc(1, sizeof *j);
  j->id = ++g_job_seq;
  j->kind = kind;
  j->rc = -1;
  char buf[1024];
  snprintf(buf, sizeof buf, "%s/j%d", tc ? tc->probe_dir : ".", j->id);
  j->workdir = xstrdup(buf);
  j->outpath = job_capture_path(j, ".out");
  j->errpath = job_capture_path(j, ".err");
  if (tc && tc->build_dir) { char lg[1400]; snprintf(lg, sizeof lg, "%s/config.log", tc->build_dir); j->logpath = xstrdup(lg); }
  job_enqueue(j);
  return j;
}
Job *job_submit_probe_compile(Toolchain *tc, int is_cxx, const char *code, const char *extra) {
  g_job_tc = tc;
  Job *j = job_new(tc, JOB_PROBE_COMPILE);
  j->is_cxx = is_cxx; j->code = xstrdup(code ? code : ""); j->extra = xstrdup(extra ? extra : "");
  job_pump(tc);
  return j;
}
Job *job_submit_probe_link(Toolchain *tc, int is_cxx, const char *code, const char *libs) {
  g_job_tc = tc;
  Job *j = job_new(tc, JOB_PROBE_LINK);
  j->is_cxx = is_cxx; j->code = xstrdup(code ? code : ""); j->extra = xstrdup(libs ? libs : "");
  job_pump(tc);
  return j;
}
Job *job_submit_probe_flag(Toolchain *tc, int is_cxx, const char *flag) {
  g_job_tc = tc;
  Job *j = job_new(tc, JOB_PROBE_FLAG);
  j->is_cxx = is_cxx;
  j->code = xstrdup("int main(void){return 0;}\n");
  j->extra = xstrdup(flag ? flag : "");
  job_pump(tc);
  return j;
}
Job *job_submit_pkgconfig(Toolchain *tc, const char *args) {
  g_job_tc = tc;
  Job *j = job_new(tc, JOB_PKGCONFIG);
  char buf[8192];
  const char *exe = toolchain_get_pkg_config(tc);
  if (!exe || !*exe) snprintf(buf, sizeof buf, "false");
  else snprintf(buf, sizeof buf, "%s %s", exe, args ? args : "");
  j->cmd = xstrdup(buf);
  job_pump(tc);
  return j;
}
Job *job_submit_command(const char *cmd) {
  Job *j = job_new(g_job_tc, JOB_EXECUTE);
  j->cmd = xstrdup(cmd ? cmd : "true");
  job_pump(g_job_tc);
  return j;
}
static void job_harvest(void) {
  int st; pid_t p;
  while ((p = waitpid(-1, &st, WNOHANG)) > 0) {
    for (Job *j = g_jobs_head; j; j = j->next) {
      if (j->pid == p && j->state == 1) {
        j->state = 2;
        j->rc = WIFEXITED(st) ? WEXITSTATUS(st) : -1;
        break;
      }
    }
  }
}
static char *read_capture(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return xstrdup("");
  size_t cap = 65536, len = 0;
  char *buf = malloc(cap);
  size_t n;
  while ((n = fread(buf + len, 1, cap - len - 1, f)) > 0) {
    len += n;
    if (len + 4096 >= cap) { cap *= 2; buf = realloc(buf, cap); }
  }
  fclose(f);
  buf[len] = 0;
  return buf;
}
char *job_wait(Job *j, int *rc_out, char **err_out) {
  if (!j) { if (rc_out) *rc_out = -1; if (err_out) *err_out = xstrdup(""); return xstrdup(""); }
  if (j->state == 0) {
    long _spins = 0;
    while (j->state == 0) {
      job_pump(g_job_tc);
      if (j->state != 0) break;
      _spins++;
      if (_spins > 5000) { j->state = 2; j->rc = -1; break; }
      struct timespec ts; ts.tv_sec = 0; ts.tv_nsec = 2000000;
      nanosleep(&ts, NULL);
    }
  }
  if (j->state == 1 && j->pid > 0) {
    int st = 0;
    for (;;) {
      pid_t _w = waitpid(j->pid, &st, 0);
      if (_w == j->pid) { j->state = 2; j->rc = WIFEXITED(st) ? WEXITSTATUS(st) : -1; break; }
      if (_w < 0 && errno == EINTR) continue;
      if (j->state != 2) { j->state = 2; j->rc = -1; }
      break;
    }
    job_harvest();
    job_pump(g_job_tc);
  }
  if (j->kind == JOB_PROBE_FLAG && j->rc == 0) {
    char *_fo = read_capture(j->outpath);
    char *_fe = read_capture(j->errpath);
    if (flag_output_bad(_fo, j->is_cxx) || flag_output_bad(_fe, j->is_cxx)) j->rc = 1;
    free(_fo); free(_fe);
  }
  if (rc_out) *rc_out = j->rc;
  if (err_out) *err_out = read_capture(j->errpath);
  {
    char *o = read_capture(j->outpath);
    char *e = read_capture(j->errpath);
    if (j->logpath && (j->kind == JOB_PROBE_COMPILE || j->kind == JOB_PROBE_LINK || j->kind == JOB_PROBE_FLAG)) {
      FILE *f = fopen(j->logpath, "a");
      if (f) {
        fprintf(f, "\n===== job %d kind %d rc %d =====\ncommand: %s\nstdout:\n%s\nstderr:\n%s\n",
                j->id, j->kind, j->rc, j->cmd ? j->cmd : "", o ? o : "", e ? e : "");
        fclose(f);
      }
    }
    free(o); free(e);
  }
  return read_capture(j->outpath);
}
void job_free(Job *j) {
  if (!j) return;
  job_unlink(j);
  if (j->logpath && (j->kind == JOB_PROBE_COMPILE || j->kind == JOB_PROBE_LINK || j->kind == JOB_PROBE_FLAG)) {
    char *o = read_capture(j->outpath); char *e = read_capture(j->errpath);
    FILE *f = fopen(j->logpath, "a");
    if (f) { fprintf(f, "\n===== job %d free rc %d =====\ncommand: %s\nstdout:\n%s\nstderr:\n%s\n", j->id, j->rc, j->cmd?j->cmd:"", o?o:"", e?e:""); fclose(f); }
    free(o); free(e);
  }
  if (j->workdir) {
    /* best-effort cleanup of capture files; probe sources stay for debug */
    unlink(j->outpath); unlink(j->errpath);
  }
  free(j->cmd); free(j->code); free(j->extra); free(j->workdir); free(j->outpath); free(j->errpath); free(j->logpath);
  free(j);
}
void job_drain_all(void) {
  for (;;) {
    int pending = 0;
    for (Job *j = g_jobs_head; j; j = j->next) if (j->state != 2) { pending = 1; break; }
    if (!pending) break;
    job_pump(g_job_tc);
    struct timespec ts; ts.tv_sec = 0; ts.tv_nsec = 5000000;
    nanosleep(&ts, NULL);
  }
  /* Free only jobs with no userdata owner. Owned jobs stay allocated until
     their userdata GC runs (job_gc), which is the single free for them. */
  Job *j = g_jobs_head;
  while (j) {
    Job *nx = j->next;
    if (!j->owned_by_ud) job_free(j);
    j = nx;
  }
}

int probe_compile(Toolchain *tc, int is_cxx, const char *code, const char *extra_flags) {
  return do_probe(tc, is_cxx, code, extra_flags, 0, NULL);
}
int probe_link(Toolchain *tc, int is_cxx, const char *code, const char *libs) {
  return do_probe(tc, is_cxx, code, libs, 1, "probe_bin");
}
int probe_flag_ok(Toolchain *tc, int is_cxx, const char *flag) {
  return do_probe_flag(tc, is_cxx, flag);
}
char *probe_run(Toolchain *tc, const char *const *argv, int *rc) {
  size_t cap = 8192, len = 0; char *cmd = malloc(cap);
  if (!cmd) { if (rc) *rc = -1; return ""; }
  cmd[0] = 0;
  for (int i = 0; argv && argv[i]; i++) {
    size_t al = strlen(argv[i]) + 1;
    if (len + al + 1 > cap) { while (len + al + 1 > cap) cap *= 2; char *nc = realloc(cmd, cap); if (!nc) break; cmd = nc; }
    memcpy(cmd + len, argv[i], al - 1); len += al - 1; cmd[len++] = ' '; cmd[len] = 0;
  }
  static char outbuf[65536]; int r = run_shell(cmd, (char *[1]){outbuf}, sizeof outbuf);
  free(cmd);
  (void)tc; if (rc) *rc = r; return outbuf;
}
void toolchain_set_pkg_config(Toolchain *tc, const char *exe) {
  if (!tc) return;
  free(tc->pkg_config_override);
  tc->pkg_config_override = xstrdup(exe ? exe : "");
}
const char *toolchain_get_pkg_config(Toolchain *tc) {
  if (!tc) return "";
  if (tc->pkg_config_override && tc->pkg_config_override[0]) return tc->pkg_config_override;
  const char *e = getenv("PKG_CONFIG");
  if (e && *e) return e;
  if (tc->pkg_config && tc->pkg_config[0] && tool_exists(tc->pkg_config)) return tc->pkg_config;
  if (tool_exists("pkg-config")) return "pkg-config";
  return "";
}
char *pkg_config_run(Toolchain *tc, const char *args, int *rc) {
  const char *exe = toolchain_get_pkg_config(tc);
  if (!exe || !*exe) { if (rc) *rc = -1; return ""; }
  char cmd[8192]; snprintf(cmd, sizeof cmd, "%s %s", exe, args);
  if (tc->verbose) fprintf(stderr, "[pkg-config] %s\n", cmd);
  static char outbuf[65536]; int r = run_shell(cmd, (char *[1]){outbuf}, sizeof outbuf);
  if (tc->verbose) fprintf(stderr, "[pkg-config] rc=%d out=[%s]\n", r, outbuf);
  if (rc) *rc = r; return outbuf;
}
