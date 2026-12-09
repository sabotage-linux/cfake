#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>
#include <libgen.h>
#include <sys/wait.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <glob.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include "probe.h"
#include "engine.h"
#include "emit.h"

/* ---- shared state passed to Lua as upvalues via registry ---- */
static Toolchain *G_tc;
static const char *G_srcdir, *G_builddir;
static char g_share[2048];
static char g_argv0[2048];

static void resolve_exe_path(const char *argv0, char *out, size_t outsz) {
  out[0] = 0;
  /* /proc/self/exe is reliable for a directly exec'd binary. */
  char exebuf[2048];
  ssize_t el = readlink("/proc/self/exe", exebuf, sizeof exebuf - 1);
  if (el > 0) { exebuf[el] = 0;
    if (!strstr(exebuf, "busybox") && !strstr(exebuf, "/sh") && access(exebuf, X_OK) == 0) { snprintf(out, outsz, "%s", exebuf); return; }
  }
  const char *a0 = argv0 ? argv0 : "";
  if (a0[0] == '/') { snprintf(out, outsz, "%s", a0); return; }
  if (strchr(a0, '/')) { snprintf(out, outsz, "%s", a0); return; }
  /* Bare name: search PATH. */
  const char *path = getenv("PATH");
  if (path) {
    char pbuf[4096]; snprintf(pbuf, sizeof pbuf, "%s", path);
    for (char *tok = strtok(pbuf, ":"); tok; tok = strtok(NULL, ":")) {
      char cand[2048]; snprintf(cand, sizeof cand, "%s/%s", tok, a0);
      if (access(cand, X_OK) == 0) { snprintf(out, outsz, "%s", cand); return; }
    }
  }
  snprintf(out, outsz, "%s", a0);
}
const char *repl_share_dir(const char *argv0) {
  snprintf(g_argv0, sizeof g_argv0, "%s", argv0 ? argv0 : "");
  const char *env = getenv("CMAKE_REPL_SHARE");
  if (env && *env) { snprintf(g_share, sizeof g_share, "%s", env); return g_share; }
  static char exebuf[2048];
  resolve_exe_path(argv0, exebuf, sizeof exebuf);
  const char *exe = exebuf;
  /* <prefix>/bin/cmake-repl -> <prefix>/share/cmake-repl */
  char buf[2048]; snprintf(buf, sizeof buf, "%s", exe ? exe : "cmake-repl");
  char *slash = strrchr(buf, '/');
  if (slash) {
    *slash = 0;
    /* buf = .../bin ; strip last component */
    char *s2 = strrchr(buf, '/');
    if (s2) { *s2 = 0; snprintf(g_share, sizeof g_share, "%s/share/cmake-repl", buf); return g_share; }
  }
  snprintf(g_share, sizeof g_share, "share/cmake-repl");
  return g_share;
}
static Toolchain *tc_of(lua_State *L) { (void)L; return G_tc; }

/* ---- C bindings exposed to eval.lua ---- */
static int l_probe_compile(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *code = luaL_optstring(L, 2, "int main(void){return 0;}");
  const char *extra = luaL_optstring(L, 3, "");
  lua_pushboolean(L, probe_compile(tc, is_cxx, code, extra));
  return 1;
}
static int l_probe_link(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *code = luaL_optstring(L, 2, "int main(void){return 0;}");
  const char *libs = luaL_optstring(L, 3, "");
  lua_pushboolean(L, probe_link(tc, is_cxx, code, libs));
  return 1;
}
static int l_probe_flag(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *flag = luaL_optstring(L, 2, "");
  lua_pushboolean(L, probe_flag_ok(tc, is_cxx, flag));
  return 1;
}
static void mkdir_p_c(const char *path) {
  if (!path || !*path) return;
  char buf[4096]; size_t n = strlen(path); if (n >= sizeof buf) return;
  memcpy(buf, path, n + 1);
  for (size_t i = 1; i < n; i++) if (buf[i] == '/') { buf[i] = 0; mkdir(buf, 0755); buf[i] = '/'; }
  mkdir(buf, 0755);
}
static int l_mkdir_p(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  mkdir_p_c(p);
  return 0;
}
static int l_is_dir(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  struct stat st;
  lua_pushboolean(L, stat(p, &st) == 0 && S_ISDIR(st.st_mode));
  return 1;
}
static int l_file_exists(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  struct stat st;
  lua_pushboolean(L, stat(p, &st) == 0 && !S_ISDIR(st.st_mode));
  return 1;
}
static int l_is_symlink(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  struct stat st;
  lua_pushboolean(L, lstat(p, &st) == 0 && S_ISLNK(st.st_mode));
  return 1;
}
static int l_access(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  const char *m = luaL_optstring(L, 2, "r");
  int mode = (m[0] == 'w') ? W_OK : (m[0] == 'x') ? X_OK : R_OK;
  lua_pushboolean(L, access(p, mode) == 0);
  return 1;
}
static int l_glob(lua_State *L) {
  /* repl.glob(pattern) -> table of matches via glob(3) */
  const char *pat = luaL_optstring(L, 1, "");
  glob_t g; memset(&g, 0, sizeof g);
  lua_newtable(L);
  if (glob(pat, 0, NULL, &g) == 0) {
    for (size_t i = 0; i < g.gl_pathc; i++) {
      lua_pushstring(L, g.gl_pathv[i]);
      lua_rawseti(L, -2, (lua_Integer)i + 1);
    }
  }
  globfree(&g);
  return 1;
}
static int l_pkg_config(lua_State *L) {
  Toolchain *tc = tc_of(L);
  const char *args = luaL_optstring(L, 1, "");
  int rc = 0; char *out = pkg_config_run(tc, args, &rc);
  lua_pushstring(L, out); lua_pushinteger(L, rc); return 2;
}
static int l_toolchain(lua_State *L) {
  Toolchain *tc = tc_of(L);
  lua_newtable(L);
  lua_pushstring(L, tc->cc); lua_setfield(L, -2, "CC");
  lua_pushstring(L, tc->cxx); lua_setfield(L, -2, "CXX");
  lua_pushstring(L, tc->hostcc); lua_setfield(L, -2, "HOSTCC");
  lua_pushstring(L, tc->hostcxx); lua_setfield(L, -2, "HOSTCXX");
  lua_pushstring(L, tc->cppflags); lua_setfield(L, -2, "CPPFLAGS");
  lua_pushstring(L, tc->cflags); lua_setfield(L, -2, "CFLAGS");
  lua_pushstring(L, tc->cxxflags); lua_setfield(L, -2, "CXXFLAGS");
  lua_pushstring(L, tc->ldflags); lua_setfield(L, -2, "LDFLAGS");
  lua_pushstring(L, tc->cross_compile); lua_setfield(L, -2, "CROSS_COMPILE");
  lua_pushstring(L, tc->ar); lua_setfield(L, -2, "AR");
  lua_pushstring(L, tc->ranlib); lua_setfield(L, -2, "RANLIB");
  lua_pushstring(L, tc->strip); lua_setfield(L, -2, "STRIP");
  lua_pushstring(L, tc->pkg_config); lua_setfield(L, -2, "PKG_CONFIG");
  lua_pushboolean(L, is_cross(tc)); lua_setfield(L, -2, "CROSSCOMPILING");
  lua_pushstring(L, tc->target_name); lua_setfield(L, -2, "TARGET_NAME");
  lua_pushstring(L, tc->target_processor); lua_setfield(L, -2, "TARGET_PROCESSOR");
  lua_pushstring(L, tc->target_triplet); lua_setfield(L, -2, "TARGET_TRIPLET");
  lua_pushstring(L, tc->host_name); lua_setfield(L, -2, "HOST_NAME");
  lua_pushstring(L, tc->host_processor); lua_setfield(L, -2, "HOST_PROCESSOR");
  lua_pushstring(L, tc->host_triplet); lua_setfield(L, -2, "HOST_TRIPLET");
  lua_pushstring(L, tc->target_macros); lua_setfield(L, -2, "TARGET_MACROS");
  lua_pushstring(L, tc->host_macros); lua_setfield(L, -2, "HOST_MACROS");
  return 1;
}
static char *build_shell_cmd(lua_State *L, int idx) {
  /* Build a shell-quoted command line from argv table at idx. */
  luaL_checktype(L, idx, LUA_TTABLE);
  size_t cap = 4096, len = 0;
  char *cmd = malloc(cap);
  if (!cmd) return NULL;
  cmd[0] = 0;
#if LUA_VERSION_NUM >= 502
  int n = (int)lua_rawlen(L, idx);
#else
  int n = (int)lua_objlen(L, idx);
#endif
  for (int i = 1; i <= n; i++) {
    lua_rawgeti(L, idx, i);
    const char *a = lua_tostring(L, -1);
    if (a) {
      size_t need = strlen(a) * 5 + 8;
      if (len + need + 1 > cap) { while (len + need + 1 > cap) cap *= 2; char *nc = realloc(cmd, cap); if (!nc) { free(cmd); lua_pop(L, 1); return NULL; } cmd = nc; }
      if (i > 1) { cmd[len++] = ' '; cmd[len] = 0; }
      int _safe = a[0] != 0;
      for (const char *pp = a; *pp && _safe; pp++) {
        char c = *pp;
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c=='_' || c=='@' || c=='%' || c=='+' || c=='=' || c==',' || c==':' || c=='.' || c=='/' || c=='-')) _safe = 0;
      }
      if (!_safe) {
        cmd[len++] = '\'';
        for (const char *pp = a; *pp; pp++) {
          if (*pp == '\'') { memcpy(cmd + len, "'\\''", 4); len += 4; }
          else cmd[len++] = *pp;
        }
        cmd[len++] = '\'';
        cmd[len] = 0;
      } else {
        size_t al = strlen(a);
        memcpy(cmd + len, a, al); len += al; cmd[len] = 0;
      }
    }
    lua_pop(L, 1);
  }
  return cmd;
}
static void push_job_result(lua_State *L, Job *j) {
  int rc = -1; char *err = NULL;
  char *out = job_wait(j, &rc, &err);
  job_free(j);
  lua_pushstring(L, out ? out : ""); lua_pushinteger(L, rc); lua_pushstring(L, err ? err : "");
  free(out); free(err);
}
static int l_execute(lua_State *L) {
  char *cmd = build_shell_cmd(L, 1);
  if (!cmd) { lua_pushstring(L, ""); lua_pushinteger(L, -1); lua_pushstring(L, ""); return 3; }
  if (G_tc->verbose) fprintf(stderr, "[exec] %s\n", cmd);
  Job *j = job_submit_command(cmd);
  free(cmd);
  push_job_result(L, j);
  return 3;
}

/* ---- async job bindings: submit returns job userdata, wait reaps it ---- */
static int job_gc(lua_State *L) {
  Job **pp = (Job **)luaL_checkudata(L, 1, "cmake-repl.job");
  if (*pp) { job_free(*pp); *pp = NULL; }
  return 0;
}
static Job *push_job(lua_State *L, Job *j) {
  if (!j) { lua_pushnil(L); return NULL; }
  Job **pp = (Job **)lua_newuserdata(L, sizeof(Job *));
  *pp = j;
  job_set_owned(j);
  luaL_getmetatable(L, "cmake-repl.job");
  lua_setmetatable(L, -2);
  return j;
}
static Job *get_job(lua_State *L, int idx) {
  Job **pp = (Job **)luaL_checkudata(L, idx, "cmake-repl.job");
  if (!pp || !*pp) luaL_error(L, "job already reaped");
  return *pp;
}
static int l_probe_compile_async(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *code = luaL_optstring(L, 2, "int main(void){return 0;}");
  const char *extra = luaL_optstring(L, 3, "");
  push_job(L, job_submit_probe_compile(tc, is_cxx, code, extra));
  return 1;
}
static int l_probe_link_async(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *code = luaL_optstring(L, 2, "int main(void){return 0;}");
  const char *libs = luaL_optstring(L, 3, "");
  push_job(L, job_submit_probe_link(tc, is_cxx, code, libs));
  return 1;
}
static int l_probe_flag_async(lua_State *L) {
  Toolchain *tc = tc_of(L);
  int is_cxx = lua_toboolean(L, 1);
  const char *flag = luaL_optstring(L, 2, "");
  push_job(L, job_submit_probe_flag(tc, is_cxx, flag));
  return 1;
}
static int l_pkg_config_async(lua_State *L) {
  Toolchain *tc = tc_of(L);
  const char *args = luaL_optstring(L, 1, "");
  push_job(L, job_submit_pkgconfig(tc, args));
  return 1;
}
static int l_execute_async(lua_State *L) {
  char *cmd = build_shell_cmd(L, 1);
  if (!cmd) { lua_pushnil(L); return 1; }
  if (G_tc->verbose) fprintf(stderr, "[exec] %s\n", cmd);
  Job *j = job_submit_command(cmd);
  free(cmd);
  push_job(L, j);
  return 1;
}
static int l_job_wait(lua_State *L) {
  Job *j = get_job(L, 1);
  int rc = -1; char *err = NULL;
  char *out = job_wait(j, &rc, &err);
  /* free the Job struct but keep userdata valid until GC */
  Job **pp = (Job **)luaL_checkudata(L, 1, "cmake-repl.job");
  job_free(j); *pp = NULL;
  lua_pushstring(L, out ? out : ""); lua_pushinteger(L, rc); lua_pushstring(L, err ? err : "");
  free(out); free(err);
  return 3;
}
static int l_job_pending(lua_State *L) {
  lua_pushinteger(L, job_pending_count());
  return 1;
}
static int l_job_limit_fn(lua_State *L) {
  lua_pushinteger(L, job_limit());
  return 1;
}
static int l_job_drain(lua_State *L) {
  job_drain_all();
  return 0;
}

int run_cmake(Toolchain *tc, const char *srcdir, const char *builddir,
              char **defines, int ndefines, const char *prefix_override, const char *argv0, int list_mode, const char *scriptfile) {
  G_tc = tc; G_srcdir = srcdir; G_builddir = builddir;
  lua_State *L = luaL_newstate();
  if (!L) { fprintf(stderr, "cmake-repl: error: cannot create Lua state\n"); return 1; }
  luaL_openlibs(L);
  /* eval.lua needs io/os itself. CMake scripts reach the host only through
     repl.execute (execute_process) and repl.probe_compile/link. Do not nil
     io/os here: the evaluator is trusted local code. */
  lua_newtable(L);
  lua_pushcfunction(L, l_probe_compile); lua_setfield(L, -2, "probe_compile");
  lua_pushcfunction(L, l_probe_link); lua_setfield(L, -2, "probe_link");
  lua_pushcfunction(L, l_probe_flag); lua_setfield(L, -2, "probe_flag");
  lua_pushcfunction(L, l_mkdir_p); lua_setfield(L, -2, "mkdir_p");
  lua_pushcfunction(L, l_is_dir); lua_setfield(L, -2, "is_dir");
  lua_pushcfunction(L, l_file_exists); lua_setfield(L, -2, "file_exists");
  lua_pushcfunction(L, l_glob); lua_setfield(L, -2, "glob");
  lua_pushcfunction(L, l_is_symlink); lua_setfield(L, -2, "is_symlink");
  lua_pushcfunction(L, l_access); lua_setfield(L, -2, "access");
  lua_pushcfunction(L, l_pkg_config); lua_setfield(L, -2, "pkg_config");
  lua_pushcfunction(L, l_toolchain); lua_setfield(L, -2, "toolchain");
  lua_pushcfunction(L, l_execute); lua_setfield(L, -2, "execute");
  lua_pushcfunction(L, l_probe_compile_async); lua_setfield(L, -2, "probe_compile_async");
  lua_pushcfunction(L, l_probe_link_async); lua_setfield(L, -2, "probe_link_async");
  lua_pushcfunction(L, l_probe_flag_async); lua_setfield(L, -2, "probe_flag_async");
  lua_pushcfunction(L, l_pkg_config_async); lua_setfield(L, -2, "pkg_config_async");
  lua_pushcfunction(L, l_execute_async); lua_setfield(L, -2, "execute_async");
  lua_pushcfunction(L, l_job_wait); lua_setfield(L, -2, "job_wait");
  lua_pushcfunction(L, l_job_pending); lua_setfield(L, -2, "job_pending");
  lua_pushcfunction(L, l_job_limit_fn); lua_setfield(L, -2, "job_limit");
  lua_pushcfunction(L, l_job_drain); lua_setfield(L, -2, "job_drain");
  lua_setglobal(L, "repl");
  { luaL_newmetatable(L, "cmake-repl.job");
    lua_pushcfunction(L, job_gc); lua_setfield(L, -2, "__gc");
    lua_pop(L, 1); }
  lua_pushstring(L, srcdir); lua_setglobal(L, "REPL_SRCDIR");
  lua_pushstring(L, builddir); lua_setglobal(L, "REPL_BUILDDIR");
  if (scriptfile) { lua_pushstring(L, scriptfile); lua_setglobal(L, "REPL_SCRIPT"); }
  { char exebuf[4096]; const char *exep = NULL;
    ssize_t el = readlink("/proc/self/exe", exebuf, sizeof exebuf - 1);
    if (el > 0) { exebuf[el] = 0; exep = exebuf; }
    else if (argv0) exep = argv0;
    if (exep) { lua_pushstring(L, exep); lua_setglobal(L, "REPL_EXE_PATH"); } }
  { const char *share = repl_share_dir(argv0 ? argv0 : "cmake-repl");
    lua_pushstring(L, share); lua_setglobal(L, "REPL_SHARE");
    /* dev-tree convenience: <exe-dir>/modules when present */
    static char _exebuf2[2048]; resolve_exe_path(argv0, _exebuf2, sizeof _exebuf2);
    const char *a0 = _exebuf2; const char *sl = strrchr(a0, '/');
    if (sl) { size_t dl = (size_t)(sl - a0); char dirb[2048]; if (dl >= sizeof dirb) dl = sizeof dirb - 1; memcpy(dirb, a0, dl); dirb[dl] = 0;
      char mbuf[2400]; snprintf(mbuf, sizeof mbuf, "%s/modules/GNUInstallDirs.cmake", dirb);
      if (access(mbuf, 0) == 0) { lua_pushstring(L, dirb); lua_setglobal(L, "REPL_SHARE"); } } }
  /* defines table */
  lua_newtable(L);
  for (int i = 0; i < ndefines; i++) {
    char *d = defines[i]; char *eq = strchr(d, '=');
    char name[1024]; const char *val;
    if (eq) { size_t ln = eq - d; if (ln >= sizeof name) ln = sizeof name - 1; memcpy(name, d, ln); name[ln] = 0; val = eq + 1; }
    else { snprintf(name, sizeof name, "%s", d); val = "ON"; }
    /* -DNAME="a;b" quoted values keep their quotes in argv? shell strips them; cmake -D values from add_custom_command retain quotes as part of value in upstream? Real cmake strips surrounding quotes from -D value? LLVM passes "-DNAMES=\"LLVM;CLANG\"" intending value LLVM;CLANG. Strip one surrounding quote pair if present. */
    static char qbuf[2048];
    if (val[0] == '"' && strlen(val) >= 2 && val[strlen(val)-1] == '"') { snprintf(qbuf, sizeof qbuf, "%s", val+1); qbuf[strlen(qbuf)-1] = 0; val = qbuf; }
    /* strip :TYPE suffix from value if present: name=val:BOOL -> val */
    static char vbuf[2048]; snprintf(vbuf, sizeof vbuf, "%s", val);
    char *colon = strrchr(vbuf, ':');
    if (colon && colon[1]) {
      const char *types[] = {"BOOL","STRING","PATH","FILEPATH","NUMBER","INTERNAL",0};
      for (int t = 0; types[t]; t++) if (strcmp(colon + 1, types[t]) == 0) { *colon = 0; break; }
    }
    lua_pushstring(L, vbuf); lua_setfield(L, -2, name);
  }
  if (prefix_override) { lua_pushstring(L, prefix_override); lua_setfield(L, -2, "CMAKE_INSTALL_PREFIX"); }
  lua_setglobal(L, "REPL_DEFINES");
  /* locate and load eval.lua: bundled next to binary, else src/eval.lua in dev tree */
  static char candidates_exe[2400]; candidates_exe[0] = 0;
  const char *candidates[5];
  static char c1[2400], c2[2400], c3[2400];
  { static char _sharebuf[2048]; const char *share = repl_share_dir(argv0 ? argv0 : "cmake-repl");
    snprintf(_sharebuf, sizeof _sharebuf, "%s", share); snprintf(g_share, sizeof g_share, "%s", _sharebuf); }
  /* dev tree: exe at cmake-repl/cmake-repl, modules at cmake-repl/modules, eval at cmake-repl/src/eval.lua */
  { const char *a0 = argv0 ? argv0 : ""; const char *sl = strrchr(a0, '/');
    if (sl) { size_t dl = sl - a0; char dirb[2048]; if (dl >= sizeof dirb) dl = sizeof dirb - 1; memcpy(dirb, a0, dl); dirb[dl] = 0;
      if (access(dirb, 0) == 0) {
        char mbuf[2400]; snprintf(mbuf, sizeof mbuf, "%s/modules", dirb);
        if (access(mbuf, 0) == 0) { /* REPL_SHARE points at exe dir/share fallback; modules lookup also tries <exe>/modules via env below */ }
      }
    } }
  snprintf(c1, sizeof c1, "%s/eval.lua", g_share);
  { static char _exebuf3[2048]; resolve_exe_path(argv0, _exebuf3, sizeof _exebuf3);
    const char *a0 = _exebuf3; const char *sl = strrchr(a0, '/');
    if (sl) { size_t dl = sl - a0; char dirb[2048]; if (dl >= sizeof dirb) dl = sizeof dirb - 1; memcpy(dirb, a0, dl); dirb[dl] = 0;
      snprintf(candidates_exe, sizeof candidates_exe, "%s/src/eval.lua", dirb); } }
  snprintf(c2, sizeof c2, "%s/src/eval.lua", ".");
  /* dev fallback: <exe dir>/../share... already covered; also ./cmake-repl/src/eval.lua */
  snprintf(c3, sizeof c3, "cmake-repl/src/eval.lua");
  candidates[0] = c1; candidates[1] = candidates_exe[0] ? candidates_exe : c2; candidates[2] = c2; candidates[3] = c3; candidates[4] = NULL;
  int loaded = 0;
  for (int i = 0; candidates[i]; i++) {
    if (access(candidates[i], 0) == 0) {
      if (luaL_dofile(L, candidates[i]) != 0) {
        fprintf(stderr, "cmake-repl: error in %s: %s\n", candidates[i], lua_tostring(L, -1));
        lua_close(L); return 1;
      }
      loaded = 1; break;
    }
  }
  if (!loaded) {
    if (getenv("CMAKE_REPL_DEBUG_SHARE")) {
      fprintf(stderr, "cmake-repl: share debug: c1=%s exe=%s c2=%s c3=%s argv0=%s\n", c1, candidates[1], c2, c3, argv0 ? argv0 : "(null)");
    }
    fprintf(stderr, "cmake-repl: error: eval.lua not found (looked in %s)\n", c1);
    lua_close(L); return 1;
  }
  int rc = emit_all(L, tc, srcdir, builddir, list_mode, scriptfile);
  job_drain_all();
  lua_close(L);
  return rc;
}
