#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <errno.h>
#include "probe.h"

static char *xstrdup(const char *s) { if (!s) s = ""; void *p = malloc(strlen(s) + 1); strcpy(p, s); return p; }
static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v ? v : d; }
static void mkdir_p(const char *path) {
  char buf[1024]; size_t n = strlen(path); if (n >= sizeof buf) return;
  memcpy(buf, path, n + 1);
  for (size_t i = 1; i < n; i++) if (buf[i] == '/') { buf[i] = 0; mkdir(buf, 0755); buf[i] = '/'; }
  mkdir(buf, 0755);
}
char *split_first_word(const char *s) {
  while (*s == ' ') s++;
  const char *e = s; while (*e && *e != ' ') e++;
  char *r = malloc(e - s + 1); memcpy(r, s, e - s); r[e - s] = 0; return r;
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
  const char *pc = getenv("PKG_CONFIG");
  if (!pc || !*pc) {
    const char *cand = NULL; static char buf[512];
    if (x[0]) { char t[256]; snprintf(t, sizeof t, "%spkg-config", x); if (tool_exists(t)) cand = xstrdup(t); }
    if (!cand) {
      char *prog = split_first_word(tc->cc);
      char dm[512] = "";
      char cmd[600]; snprintf(cmd, sizeof cmd, "%s -dumpmachine 2>/dev/null", prog);
      FILE *f = popen(cmd, "r"); if (f) { if (fgets(dm, sizeof dm, f)) { char *nl = strchr(dm, '\n'); if (nl) *nl = 0; } pclose(f); }
      if (dm[0]) { snprintf(buf, sizeof buf, "%s-pkg-config", dm); if (tool_exists(buf)) cand = xstrdup(buf); }
      free(prog);
    }
    pc = cand ? cand : "pkg-config";
  }
  tc->pkg_config = xstrdup(pc);
  tc->verbose = getenv("CMAKE_REPL_VERBOSE") != NULL;
  return tc;
}
void toolchain_free(Toolchain *tc) {
  if (!tc) return;
  free(tc->cc); free(tc->cxx); free(tc->hostcc); free(tc->hostcxx); free(tc->cppflags);
  free(tc->cflags); free(tc->cxxflags); free(tc->ldflags); free(tc->cross_compile);
  free(tc->ar); free(tc->ranlib); free(tc->strip); free(tc->ld_tool); free(tc->nm_tool);
  free(tc->objcopy); free(tc->pkg_config); free(tc->build_dir); free(tc->probe_dir); free(tc);
}
int is_cross(Toolchain *tc) { return tc->cross_compile[0] != 0; }
/* run shell-less via /bin/sh -c with a built command line. CC may hold spaces. */
static int run_shell(const char *cmd, char **out, size_t outsz) {
  if (out) {
    /* capture via temp file + system(): no pipe/fd interaction with the
       host process (Lua, probes) at all. */
    char tmpl[] = "/tmp/cmake-repl-cap-XXXXXX";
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
static int write_probe(Toolchain *tc, int is_cxx, const char *code) {
  char path[1400]; snprintf(path, sizeof path, "%s/%s", tc->probe_dir, src_name(is_cxx));
  FILE *f = fopen(path, "w"); if (!f) return -1; fputs(code, f); fclose(f); return 0;
}
static int do_probe(Toolchain *tc, int is_cxx, const char *code, const char *extra, int link_it, const char *outname) {
  if (write_probe(tc, is_cxx, code) < 0) return 0;
  char src[1400], out[1400], cmd[8192];
  snprintf(src, sizeof src, "%s/%s", tc->probe_dir, src_name(is_cxx));
  snprintf(out, sizeof out, "%s/%s", tc->probe_dir, outname ? outname : "probe.o");
  const char *compiler = is_cxx ? tc->cxx : tc->cc;
  const char *flags = is_cxx ? tc->cxxflags : tc->cflags;
  if (link_it)
    snprintf(cmd, sizeof cmd, "%s %s %s %s \"%s\" -o \"%s\" %s %s 2>/dev/null",
      compiler, tc->cppflags, flags, extra ? extra : "", src, out, tc->ldflags, "");
  else
    snprintf(cmd, sizeof cmd, "%s %s %s %s -c \"%s\" -o \"%s\" 2>/dev/null",
      compiler, tc->cppflags, flags, extra ? extra : "", src, out);
  if (tc->verbose) fprintf(stderr, "[probe] %s\n", cmd);
  return run_shell(cmd, NULL, 0) == 0;
}
int probe_compile(Toolchain *tc, int is_cxx, const char *code, const char *extra_flags) {
  return do_probe(tc, is_cxx, code, extra_flags, 0, NULL);
}
int probe_link(Toolchain *tc, int is_cxx, const char *code, const char *libs) {
  return do_probe(tc, is_cxx, code, libs, 1, "probe_bin");
}
int probe_flag_ok(Toolchain *tc, int is_cxx, const char *flag) {
  char buf[1024]; snprintf(buf, sizeof buf, "%s", flag);
  return probe_compile(tc, is_cxx, "int main(void){return 0;}\n", buf);
}
char *probe_run(Toolchain *tc, const char *const *argv, int *rc) {
  char cmd[8192] = ""; for (int i = 0; argv && argv[i]; i++) { strcat(cmd, argv[i]); strcat(cmd, " "); }
  static char outbuf[65536]; int r = run_shell(cmd, (char *[1]){outbuf}, sizeof outbuf);
  (void)tc; if (rc) *rc = r; return outbuf;
}
char *pkg_config_run(Toolchain *tc, const char *args, int *rc) {
  char cmd[8192]; snprintf(cmd, sizeof cmd, "%s %s", tc->pkg_config, args);
  if (tc->verbose) fprintf(stderr, "[pkg-config] %s\n", cmd);
  static char outbuf[65536]; int r = run_shell(cmd, (char *[1]){outbuf}, sizeof outbuf);
  if (tc->verbose) fprintf(stderr, "[pkg-config] rc=%d out=[%s]\n", r, outbuf);
  if (rc) *rc = r; return outbuf;
}
