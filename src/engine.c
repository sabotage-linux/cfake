#define _DEFAULT_SOURCE 1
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
#include <time.h>
#include <dirent.h>
#include <fcntl.h>
#include <ctype.h>
#include <regex.h>
#include <strings.h>
#include <stdint.h>
#include <errno.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include "probe.h"
#include "engine.h"
#include "emit.h"
#include "ere.h"
#include "hash.h"
/* tlist.h kept in tree for insert/delete paths; list hot paths use StrVec. */
/* eval.lua embedded at build time by tools/bin2c (HOSTCC). */
extern const unsigned char cfake_eval_lua[];
extern const unsigned int cfake_eval_lua_len;

/* ---- shared state passed to Lua as upvalues via registry ---- */
static Toolchain *G_tc;
static const char *G_srcdir, *G_builddir;
static char g_share[2048];
static char g_argv0[2048];

#ifndef BUILTIN_PREFIX
#define BUILTIN_PREFIX "/usr/local"
#endif

/* Resolve argv[0] to the real executable path, once per run. Result in
   g_argv0. Contains a slash: use it directly. Otherwise search PATH.
   If the found path is itself a symlink (bin/cmake -> cfake),
   readlink() it so the exe dir points at the real binary's home. */
static void resolve_exepath(const char *argv0) {
  const char *a0 = (argv0 && *argv0) ? argv0 : "cfake";
  snprintf(g_argv0, sizeof g_argv0, "%s", a0);
  if (!strchr(a0, '/')) {
    const char *p = getenv("PATH");
    char cand[2048];
    if (!p) p = "";
    while (*p) {
      const char *colon = strchr(p, ':');
      size_t plen = colon ? (size_t)(colon - p) : strlen(p);
      if (plen + strlen(a0) + 2 < sizeof cand) {
        snprintf(cand, sizeof cand, "%.*s/%s", (int)plen, p, a0);
        if (access(cand, X_OK) == 0) { snprintf(g_argv0, sizeof g_argv0, "%s", cand); break; }
      }
      if (!colon) break;
      p = colon + 1;
    }
  }
  /* Follow a symlink chain (bounded, so a loop can't spin forever).
     A relative link target is resolved against the link's directory,
     so the result stays usable as an absolute command path. */
  char target[2048];
  for (int i = 0; i < 8; i++) {
    ssize_t n = readlink(g_argv0, target, sizeof target - 1);
    if (n <= 0) break;
    target[n] = 0;
    if (target[0] == '/' || !strchr(g_argv0, '/')) {
      snprintf(g_argv0, sizeof g_argv0, "%s", target);
    } else {
      char dir[2048];
      snprintf(dir, sizeof dir, "%s", g_argv0);
      char *slash = strrchr(dir, '/');
      if (slash) {
        *slash = 0;
        snprintf(g_argv0, sizeof g_argv0, "%s/%s", dir, target);
      } else {
        snprintf(g_argv0, sizeof g_argv0, "%s", target);
      }
    }
  }
  /* Make the result absolute: CMAKE_COMMAND is used from build
     directories far below the configure-time cwd. */
  if (g_argv0[0] != '/') {
    char cwd[2048];
    if (getcwd(cwd, sizeof cwd)) {
      char tmp[2048];
      snprintf(tmp, sizeof tmp, "%s/%s", cwd, g_argv0);
      snprintf(g_argv0, sizeof g_argv0, "%s", tmp);
    }
  }
  /* Collapse /./ and duplicate slashes so the path matches what the
     user typed (and config.mak stays tidy). */
  {
    char out[2048];
    size_t o = 0;
    for (size_t i = 0; g_argv0[i] && o + 1 < sizeof out; ) {
      if (g_argv0[i] == '/' && g_argv0[i + 1] == '.'
          && (g_argv0[i + 2] == '/' || g_argv0[i + 2] == 0)) {
        i += 2;
        continue;
      }
      if (g_argv0[i] == '/' && g_argv0[i + 1] == '/' && o > 0) { i++; continue; }
      out[o++] = g_argv0[i++];
    }
    out[o] = 0;
    if (o > 0) snprintf(g_argv0, sizeof g_argv0, "%s", out);
  }
}

/* Modules dir: CFAKE_SHARE env wins, else the baked-in build prefix
   (BUILTIN_PREFIX/share/cfake), else <exe>/../share/cfake.
   eval.lua itself is embedded, so no exe lookup is needed for it.
   Modules stay as installed files: projects include() them by path.
   Call resolve_exepath() first; argv0 is not used here. */
const char *repl_share_dir(const char *argv0) {
  (void)argv0;
  const char *env = getenv("CFAKE_SHARE");
  if (env && *env) { snprintf(g_share, sizeof g_share, "%s", env); return g_share; }
  { char bp[2048]; snprintf(bp, sizeof bp, "%s/share/cfake", BUILTIN_PREFIX);
    if (access(bp, F_OK) == 0) { snprintf(g_share, sizeof g_share, "%s", bp); return g_share; } }
  char buf[2048]; snprintf(buf, sizeof buf, "%s", g_argv0);
  char *slash = strrchr(buf, '/');
  if (slash) {
    *slash = 0; /* .../bin */
    char *s2 = strrchr(buf, '/');
    if (s2) { *s2 = 0; snprintf(g_share, sizeof g_share, "%s/share/cfake", buf); return g_share; }
  }
  snprintf(g_share, sizeof g_share, "share/cfake");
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
/* repl.now() -> seconds as double from CLOCK_MONOTONIC.
   On Linux/glibc/musl this call resolves in the vDSO and does not
   enter the kernel. os.clock() measures CPU time only and must not
   measure waits. Timer code in eval.lua calls this function. */
static int l_now(lua_State *L) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  lua_pushnumber(L, (lua_Number)ts.tv_sec + (lua_Number)ts.tv_nsec / 1000000000.0);
  return 1;
}
/* repl.read_file(path) -> string or nil. Full file read in C.
   nil on error, matching the old Lua miss value. Binary safe. */
static int l_read_file(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  int fd = open(p, O_RDONLY);
  if (fd < 0) { lua_pushnil(L); return 1; }
  size_t cap = 65536, len = 0;
  char *buf = (char *)malloc(cap);
  if (!buf) { close(fd); lua_pushnil(L); return 1; }
  for (;;) {
    if (len == cap) { cap *= 2; char *nb = (char *)realloc(buf, cap); if (!nb) { free(buf); close(fd); lua_pushnil(L); return 1; } buf = nb; }
    ssize_t nr = read(fd, buf + len, cap - len);
    if (nr < 0) { if (errno == EINTR) continue; free(buf); close(fd); lua_pushnil(L); return 1; }
    if (nr == 0) break;
    len += (size_t)nr;
  }
  close(fd);
  lua_pushlstring(L, buf, len);
  free(buf);
  return 1;
}
/* repl.write_file(path, data, append_bool) -> ok bool.
   Creates parent dirs. Reports false on error. */
static int l_write_file(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  size_t dlen = 0;
  const char *data = luaL_optlstring(L, 2, "", &dlen);
  int append = lua_toboolean(L, 3);
  char dbuf[4096];
  const char *slash = strrchr(p, '/');
  if (slash && slash != p) {
    size_t dn = (size_t)(slash - p);
    if (dn < sizeof dbuf) { memcpy(dbuf, p, dn); dbuf[dn] = 0; mkdir_p_c(dbuf); }
  }
  int flags = O_WRONLY | O_CREAT | (append ? O_APPEND : O_TRUNC);
  int fd = open(p, flags, 0644);
  if (fd < 0) { lua_pushboolean(L, 0); return 1; }
  size_t off = 0;
  while (off < dlen) {
    ssize_t nw = write(fd, data + off, dlen - off);
    if (nw < 0) { if (errno == EINTR) continue; close(fd); lua_pushboolean(L, 0); return 1; }
    off += (size_t)nw;
  }
  int bad = close(fd) != 0;
  lua_pushboolean(L, !bad);
  return 1;
}
/* repl.copy_file(src, dst) -> ok bool. Stream copy in C. */
static int l_copy_file(lua_State *L) {
  const char *src = luaL_optstring(L, 1, "");
  const char *dst = luaL_optstring(L, 2, "");
  char dbuf[4096];
  const char *slash = strrchr(dst, '/');
  if (slash && slash != dst) {
    size_t dn = (size_t)(slash - dst);
    if (dn < sizeof dbuf) { memcpy(dbuf, dst, dn); dbuf[dn] = 0; mkdir_p_c(dbuf); }
  }
  int in = open(src, O_RDONLY);
  if (in < 0) { lua_pushboolean(L, 0); return 1; }
  /* Self-copy must keep the data. Opening the same file with
     O_TRUNC empties it before the first read. Compare inodes
     first and report success without touching the file. */
  {
    struct stat si, so;
    if (fstat(in, &si) == 0 && stat(dst, &so) == 0 &&
        si.st_dev == so.st_dev && si.st_ino == so.st_ino) {
      close(in);
      lua_pushboolean(L, 1);
      return 1;
    }
  }
  int out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (out < 0) { close(in); lua_pushboolean(L, 0); return 1; }
  char buf[65536];
  int ok = 1;
  for (;;) {
    ssize_t nr = read(in, buf, sizeof buf);
    if (nr < 0) { if (errno == EINTR) continue; ok = 0; break; }
    if (nr == 0) break;
    ssize_t off = 0;
    while (off < nr) {
      ssize_t nw = write(out, buf + off, (size_t)(nr - off));
      if (nw < 0) { if (errno == EINTR) continue; ok = 0; break; }
      off += nw;
    }
    if (!ok) break;
  }
  close(in);
  if (close(out) != 0) ok = 0;
  lua_pushboolean(L, ok);
  return 1;
}
/* glob match for one basename. * and ? and [..] with ranges and
   negation [!..]. No path logic here; callers pass one name part. */
static int glob_match_here(const char *pat, const char *str) {
  for (;;) {
    char pc = *pat;
    if (pc == 0) return *str == 0;
    if (pc == '*') {
      while (*pat == '*') pat++;
      if (*pat == 0) return 1;
      for (const char *s = str; ; s++) {
        if (glob_match_here(pat, s)) return 1;
        if (*s == 0) return 0;
      }
    }
    if (*str == 0) return 0;
    if (pc == '?') { pat++; str++; continue; }
    if (pc == '[') {
      const char *p = pat + 1;
      int neg = 0;
      if (*p == '!' || *p == '^') { neg = 1; p++; }
      int matched = 0, first = 1;
      unsigned char sc = (unsigned char)*str;
      while (*p && (*p != ']' || first)) {
        first = 0;
        if (p[1] == '-' && p[2] && p[2] != ']') {
          if (sc >= (unsigned char)p[0] && sc <= (unsigned char)p[2]) matched = 1;
          p += 3;
        } else {
          if ((unsigned char)*p == sc) matched = 1;
          p++;
        }
      }
      if (*p != ']') return 0;
      if (matched == neg) return 0;
      pat = p + 1; str++; continue;
    }
    if (pc == '\\' && pat[1]) pat++;
    if (*pat != *str) return 0;
    pat++; str++;
  }
}
/* Directory walk for repl.find_files. */
static char *xstrdup(const char *s);
typedef struct { char **v; size_t n, cap; } StrVec;
/* Append-only string vector for CMake list paths. Amortised O(1)
   append, O(1) index, cache-friendly scan. Replaces every tlist
   use in the list bindings below. tlist stays for insert/delete
   paths only (l_list_remove_at). */
static int cvec_push(StrVec *sv, char *s) {
  if (sv->n == sv->cap) {
    size_t nc = sv->cap ? sv->cap * 2 : 16;
    char **nv = (char **)realloc(sv->v, nc * sizeof(char *));
    if (!nv) return 0;
    sv->v = nv; sv->cap = nc;
  }
  sv->v[sv->n++] = s;
  return 1;
}
static void cvec_free_all(StrVec *sv) {
  for (size_t i = 0; i < sv->n; i++) free(sv->v[i]);
  free(sv->v);
  sv->v = NULL; sv->n = sv->cap = 0;
}
static char *cvec_join(StrVec *sv) {
  if (sv->n == 0) return xstrdup("");
  size_t cap = 256, len = 0;
  char *out = (char *)malloc(cap);
  if (!out) return NULL;
  out[0] = 0;
  for (size_t i = 0; i < sv->n; i++) {
    const char *e = sv->v[i] ? sv->v[i] : "";
    if (i > 0) {
      if (len + 2 > cap) { while (len + 2 > cap) cap *= 2; out = (char *)realloc(out, cap); if (!out) return NULL; }
      out[len++] = ';'; out[len] = 0;
    }
    for (const char *q = e; *q; q++) {
      size_t need = (*q == ';' || *q == '\001') ? 2 : 1;
      if (len + need + 1 > cap) { while (len + need + 1 > cap) cap *= 2; out = (char *)realloc(out, cap); if (!out) return NULL; }
      if (*q == ';' || *q == '\001') { out[len++] = '\\'; out[len++] = ';'; }
      else out[len++] = *q;
      out[len] = 0;
    }
  }
  return out;
}
static int sv_push(StrVec *sv, const char *s, size_t len) {
  if (sv->n == sv->cap) {
    size_t nc = sv->cap ? sv->cap * 2 : 256;
    char **nv = (char **)realloc(sv->v, nc * sizeof(char *));
    if (!nv) return 0;
    sv->v = nv; sv->cap = nc;
  }
  char *copy = (char *)malloc(len + 1);
  if (!copy) return 0;
  memcpy(copy, s, len); copy[len] = 0;
  sv->v[sv->n++] = copy;
  return 1;
}
static void walk_find(const char *dir, const char *basepat, int follow, StrVec *out) {
  DIR *d = opendir(dir);
  if (!d) return;
  struct dirent *de;
  while ((de = readdir(d)) != NULL) {
    if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
    char path[4096];
    size_t dl = strlen(dir), nl = strlen(de->d_name);
    int slash = !(dl > 0 && dir[dl - 1] == '/');
    if (dl + (size_t)slash + nl + 1 > sizeof path) continue;
    memcpy(path, dir, dl);
    if (slash) path[dl++] = '/';
    memcpy(path + dl, de->d_name, nl + 1);
    unsigned char dt = de->d_type;
    if (dt == DT_UNKNOWN) {
      struct stat st;
      if (lstat(path, &st) == 0) dt = S_ISDIR(st.st_mode) ? DT_DIR : S_ISLNK(st.st_mode) ? DT_LNK : DT_REG;
      else continue;
    }
    if (dt == DT_DIR) {
      walk_find(path, basepat, follow, out);
    } else if (dt == DT_LNK && follow) {
      struct stat st;
      if (stat(path, &st) == 0 && S_ISDIR(st.st_mode)) walk_find(path, basepat, follow, out);
      else if (glob_match_here(basepat, de->d_name)) sv_push(out, path, strlen(path));
    } else if (dt == DT_LNK) {
      /* no-follow mode never reports links, matching find -type f */
    } else if (dt == DT_REG) {
      if (glob_match_here(basepat, de->d_name)) sv_push(out, path, strlen(path));
    }
  }
  closedir(d);
}
static int cmp_str(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}
/* repl.find_files(root, basepat, follow_bool) -> sorted table.
   One C walk replaces one find+sort process pair per pattern. */
static int l_find_files(lua_State *L) {
  const char *root = luaL_optstring(L, 1, ".");
  const char *pat = luaL_optstring(L, 2, "*");
  int follow = lua_toboolean(L, 3);
  StrVec sv; memset(&sv, 0, sizeof sv);
  struct stat st;
  if (stat(root, &st) == 0 && S_ISDIR(st.st_mode)) walk_find(root, pat, follow, &sv);
  if (sv.n > 1) qsort(sv.v, sv.n, sizeof(char *), cmp_str);
  lua_newtable(L);
  for (size_t i = 0; i < sv.n; i++) {
    lua_pushstring(L, sv.v[i]);
    lua_rawseti(L, -2, (lua_Integer)i + 1);
    free(sv.v[i]);
  }
  free(sv.v);
  return 1;
}
/* ---- CMake list operations on tlist ----
   CMake lists are semicolon-joined strings with backslash escapes.
   The wire form here converts each element to a heap char* owned by
   the treap items. Helpers split on unescaped separators and join
   with escapes. Element text stays fully general: bytes except NUL. */
static int cmp_strp(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}
static char *xstrdup(const char *s) {
  size_t n = strlen(s) + 1;
  char *p = (char *)malloc(n);
  if (p) memcpy(p, s, n);
  return p;
}
static int split_cmake_list(const char *s, StrVec *out) {
  if (!s || !*s) return 1;
  size_t cap = 64, len = 0;
  char *cur = (char *)malloc(cap);
  if (!cur) return 0;
  cur[0] = 0; /* first flush may see an empty element before any append */
  for (size_t i = 0;; i++) {
    char c = s[i];
    if (c == 0 || c == ';') {
      char *copy = xstrdup(cur);
      if (!copy || !cvec_push(out, copy)) { free(copy); free(cur); return 0; }
      len = 0; cur[0] = 0;
      if (c == 0) break;
      continue;
    }
    if (c == '\001') {
      /* protected literal semicolon from the parser: element char */
      if (len + 2 > cap) { cap *= 2; cur = (char *)realloc(cur, cap); if (!cur) return 0; }
      cur[len++] = ';'; cur[len] = 0;
      continue;
    }
    if (c == '\\' && s[i + 1] == ';') {
      if (len + 2 > cap) { cap *= 2; cur = (char *)realloc(cur, cap); if (!cur) return 0; }
      cur[len++] = ';'; cur[len] = 0; i++;
      continue;
    }
    if (len + 2 > cap) { cap *= 2; cur = (char *)realloc(cur, cap); if (!cur) return 0; }
    cur[len++] = c; cur[len] = 0;
  }
  free(cur);
  return 1;
}
/* repl.list_split(s) -> table of elements. Empty string gives {}.
   A trailing separator keeps a trailing empty element. */
static int l_list_split(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  StrVec sv; memset(&sv, 0, sizeof sv);
  if (!split_cmake_list(s, &sv)) { cvec_free_all(&sv); lua_newtable(L); return 1; }
  lua_newtable(L);
  for (size_t i = 0; i < sv.n; i++) {
    lua_pushlstring(L, sv.v[i], strlen(sv.v[i]));
    lua_rawseti(L, -2, (lua_Integer)i + 1);
  }
  cvec_free_all(&sv);
  return 1;
}
/* repl.list_join(table) -> joined string. */
static int l_list_join(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  StrVec sv; memset(&sv, 0, sizeof sv);
#if LUA_VERSION_NUM >= 502
  int n = (int)lua_rawlen(L, 1);
#else
  int n = (int)lua_objlen(L, 1);
#endif
  for (int i = 1; i <= n; i++) {
    lua_rawgeti(L, 1, i);
    const char *e = lua_tostring(L, -1);
    char *copy = xstrdup(e ? e : "");
    if (!copy || !cvec_push(&sv, copy)) { free(copy); lua_pop(L, 1); break; }
    lua_pop(L, 1);
  }
  char *joined = cvec_join(&sv);
  lua_pushstring(L, joined ? joined : "");
  free(joined);
  cvec_free_all(&sv);
  return 1;
}
/* repl.list_get(s, idx) -> element or nil. Negative idx counts
   from the end. idx out of range gives nil. Single pass over the
   source bytes: skip elements before idx, decode only the target
   slice (\; and \001 become ';'). No vector, no copies except
   the result. */
static int l_list_get(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  lua_Integer idx = luaL_optinteger(L, 2, 0);
  if (!s || !*s) { lua_pushnil(L); return 1; }
  if (idx < 0) {
    lua_Integer n = 1;
    for (size_t i = 0; s[i]; i++) {
      if (s[i] == '\\' && s[i + 1] == ';') { i++; continue; }
      if (s[i] == ';') n++;
    }
    idx = n + idx;
    if (idx < 0) { lua_pushnil(L); return 1; }
  }
  size_t slen = strlen(s);
  /* Trailing separator: the element after it is empty and starts
     at slen. Handle that final empty element explicitly. */
  if (idx > 0 && slen > 0 && s[slen - 1] == ';') {
    /* count separators to find the last element index */
    lua_Integer n = 1;
    for (size_t k = 0; k < slen; k++) {
      if (s[k] == '\\' && k + 1 < slen && s[k + 1] == ';') { k++; continue; }
      if (s[k] == ';') n++;
    }
    if (idx == n - 1) { lua_pushstring(L, ""); return 1; }
    if (idx > n - 1) { lua_pushnil(L); return 1; }
  }
  size_t i = 0;
  lua_Integer cur = 0;
  while (i < slen) {
    if (cur == idx) {
      /* decode target element [i, end) into a fresh buffer */
      size_t cap = 64, len = 0;
      char *buf = (char *)malloc(cap);
      if (!buf) { lua_pushnil(L); return 1; }
      for (; i < slen; i++) {
        char c = s[i];
        if (c == ';') break;
        if (c == '\001') c = ';';
        else if (c == '\\' && i + 1 < slen && s[i + 1] == ';') { c = ';'; i++; }
        if (len + 2 > cap) { cap *= 2; buf = (char *)realloc(buf, cap); if (!buf) { lua_pushnil(L); return 1; } }
        buf[len++] = c; buf[len] = 0;
      }
      lua_pushlstring(L, buf, len);
      free(buf);
      return 1;
    }
    /* skip one element */
    if (s[i] == ';') { cur++; i++; continue; }
    if (s[i] == '\\' && i + 1 < slen && s[i + 1] == ';') { i += 2; continue; }
    i++;
  }
  lua_pushnil(L);
  return 1;
}
/* repl.list_len(s) -> count. Counts separators; no copies. */
static int l_list_len(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  if (!s || !*s) { lua_pushinteger(L, 0); return 1; }
  lua_Integer n = 1;
  for (size_t i = 0; s[i]; i++) {
    if (s[i] == '\\' && s[i + 1] == ';') { i++; continue; }
    if (s[i] == ';') n++;
  }
  lua_pushinteger(L, n);
  return 1;
}
/* repl.list_filter(s, pat, include_bool) -> joined string.
   One regcomp serves all elements. No match keeps excluded text
   for INCLUDE and keeps matched text for EXCLUDE=false. */
static int l_list_filter(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  const char *pat = luaL_optstring(L, 2, "");
  int include = lua_toboolean(L, 3);
  StrVec src; memset(&src, 0, sizeof src);
  StrVec dst; memset(&dst, 0, sizeof dst);
  if (!split_cmake_list(s, &src)) { cvec_free_all(&src); cvec_free_all(&dst); lua_pushstring(L, s); return 1; }
  regex_t re;
  int compiled = regcomp(&re, pat, REG_EXTENDED) == 0;
  for (size_t i = 0; i < src.n; i++) {
    const char *e = src.v[i] ? src.v[i] : "";
    int m = compiled && regexec(&re, e, 0, NULL, 0) == 0;
    if (include == m) {
      char *copy = xstrdup(e);
      if (!copy || !cvec_push(&dst, copy)) { free(copy); break; }
    }
  }
  if (compiled) regfree(&re);
  char *joined = cvec_join(&dst);
  lua_pushstring(L, joined ? joined : "");
  free(joined);
  cvec_free_all(&src);
  cvec_free_all(&dst);
  return 1;
}
/* repl.list_remove_at(s, idx) -> joined string. One index only.
   Append-only vector: delete at idx by memmove. Unwired in Lua. */
static int l_list_remove_at(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  lua_Integer idx = luaL_optinteger(L, 2, 0);
  StrVec sv; memset(&sv, 0, sizeof sv);
  if (!split_cmake_list(s, &sv)) { cvec_free_all(&sv); lua_pushstring(L, s); return 1; }
  lua_Integer n = (lua_Integer)sv.n;
  lua_Integer ii = idx < 0 ? n + idx : idx;
  if (ii >= 0 && ii < n) {
    free(sv.v[ii]);
    memmove(&sv.v[ii], &sv.v[ii + 1], (sv.n - (size_t)ii - 1) * sizeof(char *));
    sv.n--;
  }
  char *joined = cvec_join(&sv);
  lua_pushstring(L, joined ? joined : "");
  free(joined);
  cvec_free_all(&sv);
  return 1;
}
/* repl.list_sort(s, insensitive_bool, descending_bool) -> joined.
   Sorts the vector payloads in place. Unwired in Lua. */
static int l_list_sort(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  int ins = lua_toboolean(L, 2);
  int desc = lua_toboolean(L, 3);
  StrVec sv; memset(&sv, 0, sizeof sv);
  if (!split_cmake_list(s, &sv)) { cvec_free_all(&sv); lua_pushstring(L, s); return 1; }
  for (size_t i = 1; i < sv.n; i++) {
    char *key = sv.v[i];
    size_t j = i;
    while (j > 0) {
      int c = ins ? strcasecmp(sv.v[j - 1], key) : strcmp(sv.v[j - 1], key);
      if (desc) c = -c;
      if (c <= 0) break;
      sv.v[j] = sv.v[j - 1]; j--;
    }
    sv.v[j] = key;
  }
  char *joined = cvec_join(&sv);
  lua_pushstring(L, joined ? joined : "");
  free(joined);
  cvec_free_all(&sv);
  return 1;
}


/* ---- TH list: parent-link treap + dup-chain hash + offset byte store ----
   Lua userdata "cfake.thlist". Payload per node: off u32, len u32, next u32 node-id.
   node-id = 0 none else id+1 index into nodes pool vector. Pool gives stable ids;
   treap links store ids, not pointers. Hash value stores head node-id.
   Store: append-only bytes. Offsets stay valid across realloc. Deleted bytes stay holes.
   Lua treats TH as mutable owned value; clone via th_clone before mutation when shared.
   Ref tracking is Lua-side (S._th_share). C side mutates in place. */
typedef struct { uint32_t prior, cnt; uint32_t l, r, p; } THNode; /* ids, 0 = none; index+1 */
typedef struct THRec {
  uint32_t prior, cnt, l, r, p;   /* treap header */
  uint32_t off, len;              /* element bytes in store */
  uint32_t next;                  /* next dup same value, node-id */
} THRec;
typedef struct {
  THRec *recs; size_t nrecs, caprecs;  /* node-id = idx+1 */
  uint32_t root;                       /* node-id */
  unsigned seed;
  char *store; size_t slen, scap;
  /* hash: open addressing; key = off/len/hash of first node */
  uint32_t *h_off;   /* per slot: off of representative element; valid if h_cnt>0 */
  uint32_t *h_len;
  uint32_t *h_head;  /* node-id chain head */
  uint32_t *h_cnt;
  uint64_t *h_hash;
  size_t hcap, hused, hlive;
  char *flat;        /* cached joined string, NULL dirty */
} THList;
static THList *th_new(void){
  THList *t = (THList *)calloc(1, sizeof(THList));
  if(!t) return NULL;
  t->seed = 385;
  t->hcap = 64;
  t->h_off = (uint32_t *)calloc(t->hcap, sizeof(uint32_t));
  t->h_len = (uint32_t *)calloc(t->hcap, sizeof(uint32_t));
  t->h_head = (uint32_t *)calloc(t->hcap, sizeof(uint32_t));
  t->h_cnt = (uint32_t *)calloc(t->hcap, sizeof(uint32_t));
  t->h_hash = (uint64_t *)calloc(t->hcap, sizeof(uint64_t));
  if(!t->h_off || !t->h_len || !t->h_head || !t->h_cnt || !t->h_hash){ free(t->h_off); free(t->h_len); free(t->h_head); free(t->h_cnt); free(t->h_hash); free(t); return NULL; }
  return t;
}
static void th_free(THList *t){
  if(!t) return;
  free(t->recs); free(t->store);
  free(t->h_off); free(t->h_len); free(t->h_head); free(t->h_cnt); free(t->h_hash);
  free(t->flat); free(t);
}
static uint32_t th_cntid(THList *t, uint32_t id){ return id ? t->recs[id-1].cnt : 0; }
static uint32_t th_size(THList *t){ return th_cntid(t, t->root); }
static void th_upd(THList *t, uint32_t id){ if(id) t->recs[id-1].cnt = 1 + th_cntid(t, t->recs[id-1].l) + th_cntid(t, t->recs[id-1].r); }
static uint32_t th_rand(THList *t){
  t->seed = t->seed * 1103515245u + 12345u;
  return (t->seed >> 1) & 0x7fffffffu;
}
static uint64_t th_hash_bytes(const char *s, size_t n){
  uint64_t h = 1469598103934665603ULL;
  for(size_t i = 0; i < n; i++){ h ^= (unsigned char)s[i]; h *= 1099511628211ULL; }
  return h;
}
static int th_store_add(THList *t, const char *s, size_t n, uint32_t *off_out){
  size_t need = t->slen + n + 1;
  if(need > t->scap){
    size_t nc = t->scap ? t->scap : 4096;
    while(nc < need) nc *= 2;
    char *nb = (char *)realloc(t->store, nc);
    if(!nb) return 0;
    t->store = nb; t->scap = nc;
  }
  *off_out = (uint32_t)t->slen;
  memcpy(t->store + t->slen, s, n);
  t->slen += n;
  t->store[t->slen++] = 0;
  return 1;
}
static int th_elem_eq(THList *t, uint32_t off, uint32_t len, uint64_t h, const char *s, size_t n, uint64_t hs){
  return h == hs && len == n && (n == 0 || memcmp(t->store + off, s, n) == 0);
}
/* hash slot find; returns slot index or SIZE_MAX when absent and !create */
#define TH_NONE ((size_t)-1)
static size_t th_hfind(THList *t, const char *s, size_t n, uint64_t h, int create){
  size_t mask = t->hcap - 1;
  size_t i = (size_t)h & mask;
  size_t tomb = TH_NONE;
  while(1){
    uint32_t c = t->h_cnt[i];
    if(c == 0 && &(t->h_hash[i])){
      /* distinguish empty vs tombstone by count sentinel: use head==UINT32_MAX for tombstone */
      if(t->h_head[i] == UINT32_MAX){
        if(tomb == TH_NONE) tomb = i;
      } else {
        if(!create) return TH_NONE;
        return tomb != TH_NONE ? tomb : i;
      }
    } else if(th_elem_eq(t, t->h_off[i], t->h_len[i], t->h_hash[i], s, n, h)){
      return i;
    }
    i = (i + 1) & mask;
  }
}
static int th_hgrow(THList *t){
  size_t ocap = t->hcap, ncap = ocap * 2;
  uint32_t *oof = (uint32_t *)calloc(ncap, sizeof(uint32_t));
  uint32_t *oln = (uint32_t *)calloc(ncap, sizeof(uint32_t));
  uint32_t *ohd = (uint32_t *)calloc(ncap, sizeof(uint32_t));
  uint32_t *oct = (uint32_t *)calloc(ncap, sizeof(uint32_t));
  uint64_t *ohs = (uint64_t *)calloc(ncap, sizeof(uint64_t));
  if(!oof || !oln || !ohd || !oct || !ohs){ free(oof); free(oln); free(ohd); free(oct); free(ohs); return 0; }
  uint32_t *pf = t->h_off, *pl = t->h_len, *ph = t->h_head, *pc = t->h_cnt; uint64_t *ps = t->h_hash;
  t->h_off = oof; t->h_len = oln; t->h_head = ohd; t->h_cnt = oct; t->h_hash = ohs; t->hcap = ncap; t->hused = t->hlive;
  for(size_t i = 0; i < ocap; i++){
    if(pc[i] == 0) continue;
    size_t j = th_hfind(t, t->store + pf[i], pl[i], ps[i], 1);
    t->h_off[j] = pf[i]; t->h_len[j] = pl[i]; t->h_head[j] = ph[i]; t->h_cnt[j] = pc[i]; t->h_hash[j] = ps[i];
  }
  free(pf); free(pl); free(ph); free(pc); free(ps);
  return 1;
}
static void th_hadd(THList *t, uint32_t off, uint32_t len, uint32_t nodeid, uint64_t h){
  if((t->hused + 1) * 10 > t->hcap * 7) th_hgrow(t);
  size_t i = th_hfind(t, t->store + off, len, h, 1);
  if(t->h_cnt[i] == 0){
    int was_tomb = (t->h_head[i] == UINT32_MAX);
    t->h_off[i] = off; t->h_len[i] = len; t->h_hash[i] = h;
    t->h_head[i] = nodeid; t->h_cnt[i] = 1;
    t->hlive++; if(!was_tomb) t->hused++;
  } else {
    t->recs[nodeid-1].next = t->h_head[i];
    t->h_head[i] = nodeid;
    t->h_cnt[i]++;
  }
}
/* returns 1 removed; new head node-id returned via head_out (0 when count hit 0) */
static int th_hremove(THList *t, uint32_t nodeid, uint32_t *head_out){
  THRec *r = &t->recs[nodeid-1];
  const char *s = t->store + r->off;
  uint64_t h = th_hash_bytes(s, r->len);
  size_t i = th_hfind(t, s, r->len, h, 0);
  if(i == TH_NONE || t->h_cnt[i] == 0){ *head_out = 0; return 0; }
  /* unlink nodeid from chain */
  uint32_t cur = t->h_head[i], prev = 0;
  while(cur){
    if(cur == nodeid){
      uint32_t nxt = t->recs[cur-1].next;
      if(prev) t->recs[prev-1].next = nxt; else t->h_head[i] = nxt;
      break;
    }
    prev = cur; cur = t->recs[cur-1].next;
  }
  t->h_cnt[i]--;
  if(t->h_cnt[i] == 0){ t->h_head[i] = UINT32_MAX; t->hlive--; *head_out = 0; }
  else *head_out = t->h_head[i];
  return 1;
}
static void th_split(THList *t, uint32_t id, uint32_t k, uint32_t *l, uint32_t *r){
  if(!id){ *l = *r = 0; return; }
  uint32_t lc = th_cntid(t, t->recs[id-1].l);
  if(lc >= k){
    th_split(t, t->recs[id-1].l, k, l, &t->recs[id-1].l);
    if(t->recs[id-1].l) t->recs[t->recs[id-1].l-1].p = id;
    *r = id; t->recs[id-1].p = 0; th_upd(t, *r);
  } else {
    th_split(t, t->recs[id-1].r, k - lc - 1, &t->recs[id-1].r, r);
    if(t->recs[id-1].r) t->recs[t->recs[id-1].r-1].p = id;
    *l = id; t->recs[id-1].p = 0; th_upd(t, *l);
  }
}
static uint32_t th_merge(THList *t, uint32_t a, uint32_t b){
  if(!a){ if(b) t->recs[b-1].p = 0; return b; }
  if(!b){ t->recs[a-1].p = 0; return a; }
  if(t->recs[a-1].prior > t->recs[b-1].prior){
    t->recs[a-1].r = th_merge(t, t->recs[a-1].r, b);
    if(t->recs[a-1].r) t->recs[t->recs[a-1].r-1].p = a;
    t->recs[a-1].p = 0; th_upd(t, a); return a;
  }
  t->recs[b-1].l = th_merge(t, a, t->recs[b-1].l);
  if(t->recs[b-1].l) t->recs[t->recs[b-1].l-1].p = b;
  t->recs[b-1].p = 0; th_upd(t, b); return b;
}
static uint32_t th_newnode(THList *t){
  if(t->nrecs == t->caprecs){
    size_t nc = t->caprecs ? t->caprecs * 2 : 128;
    THRec *nr = (THRec *)realloc(t->recs, nc * sizeof(THRec));
    if(!nr) return 0;
    t->recs = nr; t->caprecs = nc;
  }
  uint32_t id = (uint32_t)(t->nrecs + 1);
  THRec *r = &t->recs[t->nrecs++];
  memset(r, 0, sizeof *r);
  r->prior = th_rand(t);
  r->cnt = 1;
  return id;
}
static uint32_t th_getid(THList *t, uint32_t idx){
  uint32_t n = t->root;
  while(n){
    uint32_t ls = th_cntid(t, t->recs[n-1].l);
    if(idx == ls) return n;
    if(idx < ls) n = t->recs[n-1].l;
    else { idx -= ls + 1; n = t->recs[n-1].r; }
  }
  return 0;
}
static long th_rank_of(THList *t, uint32_t id){
  if(!id) return -1;
  long rank = (long)th_cntid(t, t->recs[id-1].l);
  uint32_t n = id;
  while(t->recs[n-1].p){
    uint32_t par = t->recs[n-1].p;
    if(n == t->recs[par-1].r) rank += 1 + (long)th_cntid(t, t->recs[par-1].l);
    n = par;
  }
  return rank;
}
static void th_dirty(THList *t){ free(t->flat); t->flat = NULL; }

static int th_verify(THList *t, uint32_t id, uint32_t parent, uint32_t *count, char *err, size_t errsz){
  if(!id){ *count = 0; return 1; }
  if(id > t->nrecs){ snprintf(err,errsz,"bad id %u > nrecs %zu",id,t->nrecs); return 0; }
  THRec *r = &t->recs[id-1];
  if(r->p != parent){ snprintf(err,errsz,"parent mismatch id=%u p=%u expect=%u off=%u len=%u cnt=%u",id,r->p,parent,r->off,r->len,r->cnt); return 0; }
  uint32_t lc=0, rc=0;
  if(!th_verify(t,r->l,id,&lc,err,errsz)) return 0;
  if(!th_verify(t,r->r,id,&rc,err,errsz)) return 0;
  if(r->cnt != lc+rc+1){ snprintf(err,errsz,"cnt mismatch id=%u cnt=%u l=%u r=%u off=%u len=%u",id,r->cnt,lc,rc,r->off,r->len); return 0; }
  *count = lc+rc+1;
  return 1;
}
static void th_verify_or_die(THList *t, const char *where){
  static int th_verify_on = -1;
  if(th_verify_on < 0) th_verify_on = getenv("CFAKE_TH_VERIFY") ? 1 : 0;
  if(!th_verify_on) return;
  char err[256]; uint32_t c=0;
  if(!th_verify(t,t->root,0,&c,err,sizeof err)){
    fprintf(stderr,"THVERIFY FAIL at %s: %s (nrecs=%zu size=%u)\n", where, err, t->nrecs, th_size(t));
    abort();
  }
  if(c != th_size(t)){ fprintf(stderr,"THVERIFY FAIL at %s: count %u size %u\n",where,c,th_size(t)); abort(); }
}
static int th_insert_at(THList *t, uint32_t pos, const char *s, size_t n){
  uint32_t sz = th_size(t);
  if(pos > sz) pos = sz;
  uint32_t off = 0;
  if(!th_store_add(t, s, n, &off)) return 0;
  uint32_t id = th_newnode(t);
  if(!id) return 0;
  THRec *r = &t->recs[id-1];
  r->off = off; r->len = (uint32_t)n; r->next = 0;
  uint32_t l, rr;
  th_split(t, t->root, pos, &l, &rr);
  t->root = th_merge(t, th_merge(t, l, id), rr);
  th_hadd(t, off, (uint32_t)n, id, th_hash_bytes(t->store + off, n));
  th_dirty(t);
  th_verify_or_die(t, "insert_at");
  return 1;
}
static int th_delete_at(THList *t, uint32_t pos){
  if(pos >= th_size(t)) return 0;
  uint32_t id = th_getid(t, pos);
  uint32_t l, tmp, mid, rr;
  th_split(t, t->root, pos, &l, &tmp);
  th_split(t, tmp, 1, &mid, &rr);
  t->root = th_merge(t, l, rr);
  uint32_t head = 0;
  th_hremove(t, id, &head);
  /* recycle: zero slot; pool grows monotonically (ids never reused while hash may hold stale? removed above) */
  memset(&t->recs[id-1], 0, sizeof(THRec));
  th_dirty(t);
  th_verify_or_die(t, "delete_at");
  return 1;
}
static long th_find_first(THList *t, const char *s, size_t n){
  uint64_t h = th_hash_bytes(s, n);
  size_t i = th_hfind(t, s, n, h, 0);
  if(i == TH_NONE || t->h_cnt[i] == 0) return -1;
  /* chain head is one occurrence; first in list order needs min rank over chain (dups rare) */
  long best = -1;
  uint32_t cur = t->h_head[i];
  while(cur){
    long rk = th_rank_of(t, cur);
    if(best < 0 || rk < best) best = rk;
    cur = t->recs[cur-1].next;
  }
  return best;
}
static int th_contains_q(THList *t, const char *s, size_t n){
  uint64_t h = th_hash_bytes(s, n);
  size_t i = th_hfind(t, s, n, h, 0);
  return i != TH_NONE && t->h_cnt[i] > 0;
}
static void th_inorder_ids(THList *t, uint32_t id, uint32_t *out, uint32_t *idx){
  if(!id) return;
  th_inorder_ids(t, t->recs[id-1].l, out, idx);
  out[(*idx)++] = id;
  th_inorder_ids(t, t->recs[id-1].r, out, idx);
}
static char *th_flat_str(THList *t){
  if(t->flat) return t->flat;
  uint32_t n = th_size(t);
  size_t tot = 1;
  for(uint32_t i = 0; i < t->nrecs; i++){
    if(t->recs[i].cnt) tot += (size_t)t->recs[i].len * 2 + 2;
  }
  char *out = (char *)malloc(tot);
  if(!out) return NULL;
  uint32_t *ids = n ? (uint32_t *)malloc(n * sizeof(uint32_t)) : NULL;
  if(n && !ids){ free(out); return NULL; }
  uint32_t cnt = 0;
  if(n) th_inorder_ids(t, t->root, ids, &cnt);
  size_t o = 0;
  for(uint32_t i = 0; i < n; i++){
    uint32_t id = ids[i];
    if(i) out[o++] = ';';
    if(!id) continue;
    const char *e = t->store + t->recs[id-1].off;
    uint32_t el = t->recs[id-1].len;
    for(uint32_t j = 0; j < el; j++){
      char c = e[j];
      if(c == ';' || c == '\001'){ out[o++] = '\\'; out[o++] = ';'; }
      else out[o++] = c;
    }
  }
  out[o] = 0;
  free(ids);
  t->flat = out;
  return out;
}
static THList *th_clone(THList *src){
  THList *t = th_new();
  if(!t) return NULL;
  /* grow structures once */
  uint32_t n = th_size(src);
  if(n > 0){
    t->recs = (THRec *)realloc(t->recs, (n + 8) * sizeof(THRec));
    if(!t->recs){ th_free(t); return NULL; }
    t->caprecs = n + 8;
    t->scap = src->slen ? src->slen : 4096;
    t->store = (char *)malloc(t->scap);
    if(!t->store){ th_free(t); return NULL; }
    memcpy(t->store, src->store, src->slen);
    t->slen = src->slen;
  }
  uint32_t *ids = n ? (uint32_t *)malloc(n * sizeof(uint32_t)) : NULL;
  if(n && !ids){ th_free(t); return NULL; }
  uint32_t cnt = 0;
  if(n) th_inorder_ids(src, src->root, ids, &cnt);
  /* insert in order: treap shape differs but order and values match. Hash rebuilt by inserts. */
  for(uint32_t i = 0; i < n; i++){
    uint32_t sid = ids[i];
    uint32_t off = src->recs[sid-1].off, len = src->recs[sid-1].len;
    uint32_t id = th_newnode(t);
    if(!id){ free(ids); th_free(t); return NULL; }
    THRec *r = &t->recs[id-1];
    r->off = off; r->len = len; r->next = 0;
    uint32_t l, rr;
    th_split(t, t->root, th_size(t), &l, &rr);
    t->root = th_merge(t, th_merge(t, l, id), rr);
    th_hadd(t, off, len, id, th_hash_bytes(t->store + off, len));
  }
  free(ids);
  return t;
}
static int th_remove_item(THList *t, const char *s, size_t n){
  int removed = 0;
  while(1){
    long r = th_find_first(t, s, n);
    if(r < 0) break;
    if(!th_delete_at(t, (uint32_t)r)) break;
    removed++;
  }
  return removed;
}
static int th_remove_duplicates(THList *t){
  /* keep first occurrence; iterate positions descending collects dup ranks, delete high to low */
  uint32_t n = th_size(t);
  if(n == 0) return 1;
  uint32_t *ids = (uint32_t *)malloc(n * sizeof(uint32_t));
  if(!ids) return 0;
  uint32_t cnt = 0; th_inorder_ids(t, t->root, ids, &cnt);
  /* mark duplicates by rank scan with hash presence handled by delete order: collect ranks to delete */
  uint32_t *kill = (uint32_t *)malloc(n * sizeof(uint32_t));
  if(!kill){ free(ids); return 0; }
  uint32_t nk = 0;
  /* simple O(n^2) worst only when called; large dedup uses hash chain ranks */
  for(uint32_t i = 0; i < n; i++){
    uint32_t id = ids[i];
    const char *s = t->store + t->recs[id-1].off;
    uint32_t len = t->recs[id-1].len;
    long first = th_find_first(t, s, len);
    if(first >= 0 && (uint32_t)first < i) kill[nk++] = i;
  }
  free(ids);
  for(uint32_t i = nk; i-- > 0;) th_delete_at(t, kill[i]);
  free(kill);
  return 1;
}
/* ---- Lua userdata wrappers ---- */
static THList *th_check(lua_State *L, int idx){
  THList **pp = (THList **)luaL_checkudata(L, idx, "cfake.thlist");
  if(!pp || !*pp) luaL_error(L, "thlist gone");
  return *pp;
}
static int th_gc(lua_State *L){
  THList **pp = (THList **)luaL_checkudata(L, 1, "cfake.thlist");
  if(pp && *pp){ th_free(*pp); *pp = NULL; }
  return 0;
}
static int push_th(lua_State *L, THList *t){
  if(!t){ lua_pushnil(L); return 0; }
  THList **pp = (THList **)lua_newuserdata(L, sizeof(THList *));
  *pp = t;
  luaL_getmetatable(L, "cfake.thlist");
  lua_setmetatable(L, -2);
  return 1;
}
static int l_th_new(lua_State *L){
  /* th_new(flat_string_or_nil) -> userdata. Splits flat with split_cmake_list semantics into store. */
  const char *s = luaL_optstring(L, 1, "");
  THList *t = th_new();
  if(!t){ lua_pushnil(L); return 1; }
  if(s && *s){
    StrVec sv; memset(&sv, 0, sizeof sv);
    if(!split_cmake_list(s, &sv)){ cvec_free_all(&sv); th_free(t); lua_pushnil(L); return 1; }
    for(size_t i = 0; i < sv.n; i++){
      if(!th_insert_at(t, th_size(t), sv.v[i], strlen(sv.v[i]))){ cvec_free_all(&sv); th_free(t); lua_pushnil(L); return 1; }
    }
    cvec_free_all(&sv);
  }
  push_th(L, t);
  return 1;
}
static int l_th_clone(lua_State *L){
  THList *src = th_check(L, 1);
  THList *c = th_clone(src);
  if(!c){ lua_pushnil(L); return 1; }
  push_th(L, c);
  return 1;
}
static int l_th_flat(lua_State *L){
  THList *t = th_check(L, 1);
  char *f = th_flat_str(t);
  lua_pushstring(L, f ? f : "");
  return 1;
}
static int l_th_len(lua_State *L){
  THList *t = th_check(L, 1);
  lua_pushinteger(L, (lua_Integer)th_size(t));
  return 1;
}
static int l_th_get(lua_State *L){
  THList *t = th_check(L, 1);
  lua_Integer idx = luaL_checkinteger(L, 2);
  uint32_t n = th_size(t);
  lua_Integer ii = idx < 0 ? (lua_Integer)n + idx : idx;
  if(ii < 0 || ii >= (lua_Integer)n){ lua_pushnil(L); return 1; }
  uint32_t id = th_getid(t, (uint32_t)ii);
  if(!id){ lua_pushnil(L); return 1; }
  lua_pushlstring(L, t->store + t->recs[id-1].off, t->recs[id-1].len);
  return 1;
}
static int l_th_contains(lua_State *L){
  THList *t = th_check(L, 1);
  const char *s = luaL_optstring(L, 2, "");
  lua_pushboolean(L, th_contains_q(t, s, strlen(s)));
  return 1;
}
static int l_th_find(lua_State *L){
  THList *t = th_check(L, 1);
  const char *s = luaL_optstring(L, 2, "");
  lua_pushinteger(L, (lua_Integer)th_find_first(t, s, strlen(s)));
  return 1;
}
/* th_insert_at(ud, pos_index0, table_of_elems) -> ok bool. Inserts elems in order at pos. */
static int l_th_insert_elems(lua_State *L){
  THList *t = th_check(L, 1);
  lua_Integer pos = luaL_checkinteger(L, 2);
  if(!lua_istable(L, 3)){ lua_pushboolean(L, 0); return 1; }
  uint32_t n = th_size(t);
  lua_Integer ii = pos < 0 ? (lua_Integer)n + 1 + pos : pos;
  if(ii < 0) ii = 0;
  if(ii > (lua_Integer)n) ii = n;
  int cnt = (int)lua_rawlen(L, 3);
  for(int i = 1; i <= cnt; i++){
    lua_rawgeti(L, 3, i);
    const char *e = lua_tostring(L, -1);
    int ok = th_insert_at(t, (uint32_t)ii, e ? e : "", e ? strlen(e) : 0);
    lua_pop(L, 1);
    if(!ok){ lua_pushboolean(L, 0); return 1; }
    ii++;
  }
  lua_pushboolean(L, 1);
  return 1;
}
static int l_th_append_elems(lua_State *L){
  THList *t = th_check(L, 1);
  if(!lua_istable(L, 2)){ lua_pushboolean(L, 0); return 1; }
  int cnt = (int)lua_rawlen(L, 2);
  for(int i = 1; i <= cnt; i++){
    lua_rawgeti(L, 2, i);
    const char *e = lua_tostring(L, -1);
    int ok = th_insert_at(t, th_size(t), e ? e : "", e ? strlen(e) : 0);
    lua_pop(L, 1);
    if(!ok){ lua_pushboolean(L, 0); return 1; }
  }
  lua_pushboolean(L, 1);
  return 1;
}
static int l_th_delete_at(lua_State *L){
  THList *t = th_check(L, 1);
  lua_Integer idx = luaL_checkinteger(L, 2);
  uint32_t n = th_size(t);
  lua_Integer ii = idx < 0 ? (lua_Integer)n + idx : idx;
  if(ii < 0 || ii >= (lua_Integer)n){ lua_pushboolean(L, 0); return 1; }
  lua_pushboolean(L, th_delete_at(t, (uint32_t)ii));
  return 1;
}
static int l_th_remove_item(lua_State *L){
  THList *t = th_check(L, 1);
  const char *s = luaL_optstring(L, 2, "");
  lua_pushinteger(L, th_remove_item(t, s, strlen(s)));
  return 1;
}
static int l_th_dedup(lua_State *L){
  THList *t = th_check(L, 1);
  lua_pushboolean(L, th_remove_duplicates(t));
  return 1;
}
/* th_elems(ud) -> table of strings (iteration / JOIN / TRANSFORM fallback) */
static void th_push_inorder(lua_State *L, THList *t, uint32_t id, uint32_t *idx){
  if(!id) return;
  th_push_inorder(L, t, t->recs[id-1].l, idx);
  lua_pushlstring(L, t->store + t->recs[id-1].off, t->recs[id-1].len);
  lua_rawseti(L, -2, (lua_Integer)(*idx) + 1);
  (*idx)++;
  th_push_inorder(L, t, t->recs[id-1].r, idx);
}
static int l_th_elems(lua_State *L){
  THList *t = th_check(L, 1);
  lua_newtable(L);
  uint32_t idx = 0;
  th_push_inorder(L, t, t->root, &idx);
  return 1;
}

/* repl.strings_file(path, minlen, maxlen) -> table of lines.
   Returns the lines that file(STRINGS) keeps. Binary input splits
   on non-printable runs. Text input splits on line endings. */
/* repl.genex_scan(s) -> flat token table.
   Token kinds (array part):
     "t" text chunk (literal bytes between genexes)
     "o" open: value = expr header text before the first top-level
         separator at this depth, or the full inner text when the
         expr holds no top-level separator
     "x" text inside the current genex at this depth
     "c" close of one genex
   Every token also carries a parallel depth entry via the "d"
   subtable in the result: depths[i] = depth of token i (0 = top).
   Separators , : ; split text tokens inside a genex; the Lua
   evaluator reassembles argument strings per nest level.
   Grammar: $< ... > with nesting. Unbalanced input returns the
   tokens seen so far plus a final "t" with the tail text. */
static int l_genex_scan(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  lua_newtable(L);
  int didx = lua_gettop(L);
  lua_newtable(L);
  int tidx = lua_gettop(L);
  size_t slen = strlen(s);
  size_t i = 0, tstart = 0;
  int depth = 0;
  int ntok = 0;
#define GTOK(kind, ptr, plen, dep) do { \
    ntok++; \
    lua_pushstring(L, kind); lua_rawseti(L, tidx, 2 * ntok - 1); \
    lua_pushlstring(L, ptr, plen); lua_rawseti(L, tidx, 2 * ntok); \
    lua_pushinteger(L, dep); lua_rawseti(L, didx, ntok); \
  } while (0)
  /* token layout: result[2*i-1]=kind, result[2*i]=text, d[i]=depth */
  while (i < slen) {
    if (s[i] == '$' && i + 1 < slen && s[i + 1] == '<') {
      if (i > tstart) GTOK("t", s + tstart, i - tstart, depth);
      depth++;
      ntok++; lua_pushstring(L, "o"); lua_rawseti(L, tidx, 2 * ntok - 1);
      lua_pushinteger(L, depth); lua_rawseti(L, didx, ntok);
      /* placeholder text slot; header filled at first separator */
      lua_pushstring(L, ""); lua_rawseti(L, tidx, 2 * ntok);
      i += 2; tstart = i;
      /* scan header: bytes until first separator at this depth or
         a nested open or the close of this genex */
      size_t hstart = i;
      while (i < slen) {
        if (s[i] == '$' && i + 1 < slen && s[i + 1] == '<') break;
        if (s[i] == '>') break;
        if (s[i] == ',' || s[i] == ':' || s[i] == ';') break;
        i++;
      }
      {
        lua_pushlstring(L, s + hstart, i - hstart);
        lua_rawseti(L, tidx, 2 * ntok);
      }
      tstart = i;
      /* body tokens until the matching close at this depth */
      while (i < slen) {
        if (s[i] == '$' && i + 1 < slen && s[i + 1] == '<') {
          if (i > tstart) GTOK("x", s + tstart, i - tstart, depth);
          depth++;
          ntok++; lua_pushstring(L, "o"); lua_rawseti(L, tidx, 2 * ntok - 1);
          lua_pushinteger(L, depth); lua_rawseti(L, didx, ntok);
          lua_pushstring(L, ""); lua_rawseti(L, tidx, 2 * ntok);
          i += 2;
          size_t hs2 = i;
          while (i < slen) {
            if (s[i] == '$' && i + 1 < slen && s[i + 1] == '<') break;
            if (s[i] == '>') break;
            if (s[i] == ',' || s[i] == ':' || s[i] == ';') break;
            i++;
          }
          lua_pushlstring(L, s + hs2, i - hs2);
          lua_rawseti(L, tidx, 2 * ntok);
          tstart = i;
          continue;
        }
        if (s[i] == '>') {
          if (i > tstart) GTOK("x", s + tstart, i - tstart, depth);
          depth--;
          ntok++; lua_pushstring(L, "c"); lua_rawseti(L, tidx, 2 * ntok - 1);
          lua_pushstring(L, ""); lua_rawseti(L, tidx, 2 * ntok);
          lua_pushinteger(L, depth + 1); lua_rawseti(L, didx, ntok);
          i++; tstart = i;
          break;
        }
        if (s[i] == ',' || s[i] == ':' || s[i] == ';') {
          if (i > tstart) GTOK("x", s + tstart, i - tstart, depth);
          ntok++; lua_pushstring(L, "s"); lua_rawseti(L, tidx, 2 * ntok - 1);
          lua_pushlstring(L, s + i, 1); lua_rawseti(L, tidx, 2 * ntok);
          lua_pushinteger(L, depth); lua_rawseti(L, didx, ntok);
          i++; tstart = i;
          continue;
        }
        i++;
      }
      continue;
    }
    i++;
  }
  if (i > tstart) GTOK(depth > 0 ? "x" : "t", s + tstart, i - tstart, depth);
  lua_pushinteger(L, ntok); lua_setfield(L, tidx, "n");
  lua_pushinteger(L, depth); lua_setfield(L, tidx, "open");
  lua_pushvalue(L, didx); lua_setfield(L, tidx, "d");
  lua_remove(L, didx);
  return 1;
#undef GTOK
}
/* repl.split_top(s, sep_byte) -> table of segments split on sep
   at genex depth 0. Sep is one byte (',' ':' ';'). Depth tracks
   $< nesting. Segments keep their nested genex text whole.
   Trailing segment always emitted (possibly empty), matching the
   old Lua split_top contract. */
static int l_split_top(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  const char *sep_s = luaL_optstring(L, 2, ",");
  char sep = sep_s[0] ? sep_s[0] : ',';
  lua_newtable(L);
  int tidx = lua_gettop(L);
  size_t slen = strlen(s);
  size_t seg_start = 0;
  int depth = 0;
  int nseg = 0;
  for (size_t i = 0; i < slen; i++) {
    if (s[i] == '$' && i + 1 < slen && s[i + 1] == '<') { depth++; i++; continue; }
    if (s[i] == '>' && depth > 0) { depth--; continue; }
    if (s[i] == sep && depth == 0) {
      lua_pushlstring(L, s + seg_start, i - seg_start);
      lua_rawseti(L, tidx, ++nseg);
      seg_start = i + 1;
    }
  }
  lua_pushlstring(L, s + seg_start, slen - seg_start);
  lua_rawseti(L, tidx, ++nseg);
  return 1;
}
/* repl.realpath(path) -> canonical path or nil on error.
   realpath(3) resolves . .. and every symlink in one call.
   The Lua REALPATH handler previously forked test+readlink per
   path component. Nonexistent tails need the components-up-to-
   the-existing-prefix rule below (CMake semantics): walk up to
   the longest existing prefix, realpath it, then append the
   normalized remainder. */
static int l_realpath(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  char *rp = realpath(p, NULL);
  if (rp) { lua_pushstring(L, rp); free(rp); return 1; }
  /* nonexistent tail: split at the last slash repeatedly */
  char buf[4096];
  size_t n = strlen(p);
  if (n == 0 || n >= sizeof buf) { lua_pushnil(L); return 1; }
  memcpy(buf, p, n + 1);
  /* strip trailing slashes except root */
  while (n > 1 && buf[n - 1] == '/') buf[--n] = 0;
  char tail[4096];
  size_t tlen = 0;
  tail[0] = 0;
  for (;;) {
    char *slash = strrchr(buf, '/');
    const char *last = slash ? slash + 1 : buf;
    /* prepend last component to tail */
    {
      size_t ll = strlen(last);
      memmove(tail + ll + (tlen ? 1 : 0), tail, tlen + 1);
      if (tlen) tail[ll] = '/';
      memcpy(tail, last, ll);
      tlen += ll + (tlen ? 1 : 0);
    }
    if (!slash || slash == buf) {
      /* buf is "/" or a single relative component */
      char *base = NULL;
      if (slash == buf) base = realpath("/", NULL);
      else base = realpath(".", NULL);
      if (!base) { lua_pushnil(L); return 1; }
      /* normalize tail: drop . and resolve .. lexically */
      char norm[4096];
      size_t nn = 0;
      norm[0] = 0;
      {
        char tmp[4096];
        memcpy(tmp, tail, tlen + 1);
        char *save = NULL;
        char *comp = strtok_r(tail[0] ? tmp : NULL, "/", &save);
        /* stack of components in norm (offsets rebuilt simply) */
        char stackbuf[4096];
        size_t sl = 0;
        stackbuf[0] = 0;
        while (comp) {
          if (strcmp(comp, ".") == 0 || comp[0] == 0) {
          } else if (strcmp(comp, "..") == 0) {
            char *ls = strrchr(stackbuf, '/');
            if (ls) *ls = 0; else stackbuf[0] = 0;
            sl = strlen(stackbuf);
          } else {
            if (sl) stackbuf[sl++] = '/';
            size_t cl = strlen(comp);
            memcpy(stackbuf + sl, comp, cl + 1);
            sl += cl;
          }
          comp = strtok_r(NULL, "/", &save);
        }
        nn = sl;
        memcpy(norm, stackbuf, nn + 1);
      }
      char out[8192];
      size_t bl = strlen(base);
      int absbase = (bl > 0 && base[0] == '/');
      if (absbase && bl == 1) bl = 0; /* root: base contributes "" */
      if (nn + bl + 2 < sizeof out) {
        memcpy(out, base, bl);
        if (nn) { out[bl++] = '/'; memcpy(out + bl, norm, nn + 1); }
        else out[bl] = 0;
        lua_pushstring(L, out);
      } else lua_pushnil(L);
      free(base);
      return 1;
    }
    *slash = 0;
    char *head = realpath(buf, NULL);
    if (head) {
      /* normalize tail, then join */
      char norm[4096];
      {
        char tmp[4096];
        memcpy(tmp, tail, tlen + 1);
        char stackbuf[4096];
        size_t sl = 0;
        stackbuf[0] = 0;
        char *save = NULL;
        char *comp = strtok_r(tmp, "/", &save);
        while (comp) {
          if (strcmp(comp, ".") == 0 || comp[0] == 0) {
          } else if (strcmp(comp, "..") == 0) {
            char *ls = strrchr(stackbuf, '/');
            if (ls) *ls = 0; else stackbuf[0] = 0;
            sl = strlen(stackbuf);
          } else {
            if (sl) stackbuf[sl++] = '/';
            size_t cl = strlen(comp);
            memcpy(stackbuf + sl, comp, cl + 1);
            sl += cl;
          }
          comp = strtok_r(NULL, "/", &save);
        }
        memcpy(norm, stackbuf, sl + 1);
      }
      char out[8192];
      size_t hl = strlen(head);
      if (hl == 1 && head[0] == '/') hl = 0;
      size_t nl2 = strlen(norm);
      if (hl + nl2 + 2 < sizeof out) {
        memcpy(out, head, hl);
        if (nl2) { out[hl++] = '/'; memcpy(out + hl, norm, nl2 + 1); }
        else out[hl] = 0;
        lua_pushstring(L, out);
      } else lua_pushnil(L);
      free(head);
      return 1;
    }
    n = strlen(buf);
  }
}
/* repl.path_is_prefix(prefix, path) -> bool.
   Lexical normalization in C: split on '/', drop '.' and empty,
   resolve '..' lexically (clamped at root for absolute paths,
   preserved for relative). True when normalized path equals
   normalized prefix or sits below it at a '/' boundary.
   Mirrors the Lua cmake_path IS_PREFIX handler semantics. */
static void norm_comps(const char *s, char ***outv, size_t *outn, int *abs_out) {
  StrVec sv; memset(&sv, 0, sizeof sv);
  *abs_out = (s[0] == '/');
  const char *p = s;
  while (*p) {
    while (*p == '/') p++;
    if (!*p) break;
    const char *st = p;
    while (*p && *p != '/') p++;
    size_t ln = (size_t)(p - st);
    if (ln == 1 && st[0] == '.') continue;
    if (ln == 2 && st[0] == '.' && st[1] == '.') {
      if (sv.n > 0 && strcmp(sv.v[sv.n - 1], "..") != 0) {
        free(sv.v[--sv.n]);
      } else if (!*abs_out) {
        char *dot = xstrdup("..");
        if (dot) cvec_push(&sv, dot);
      }
      continue;
    }
    char *copy = (char *)malloc(ln + 1);
    if (!copy) break;
    memcpy(copy, st, ln); copy[ln] = 0;
    if (!cvec_push(&sv, copy)) { free(copy); break; }
  }
  *outv = sv.v; *outn = sv.n;
}
static void free_comps(char **v, size_t n) {
  for (size_t i = 0; i < n; i++) free(v[i]);
  free(v);
}
static int l_path_is_prefix(lua_State *L) {
  const char *pre = luaL_optstring(L, 1, "");
  const char *pth = luaL_optstring(L, 2, "");
  char **pv = NULL, **qv = NULL;
  size_t pn = 0, qn = 0;
  int pabs = 0, qabs = 0;
  norm_comps(pre, &pv, &pn, &pabs);
  norm_comps(pth, &qv, &qn, &qabs);
  int hit = 0;
  if (pabs == qabs || (pn == 0 && !pabs)) {
    if (qn >= pn) {
      hit = 1;
      for (size_t i = 0; i < pn; i++) {
        if (strcmp(pv[i], qv[i]) != 0) { hit = 0; break; }
      }
    }
  }
  free_comps(pv, pn);
  free_comps(qv, qn);
  lua_pushboolean(L, hit);
  return 1;
}
/* repl.expand_vars(s, lookup_fn, env_fn) -> expanded string.
   One C pass finds ${...} and $ENV{...} with nesting on the name
   part. Nested names recurse in C through the same callbacks.
   lookup_fn(name) -> string value ("" when unset).
   env_fn(name) -> string value or nil.
   \002 in the input restores to $ in the output (parser escape).
   Unbalanced refs pass through literally, tail included. */
static void ev_append(lua_State *L, StrVec *out, const char *ptr, size_t len) {
  if (len == 0) return;
  char *copy = (char *)malloc(len + 1);
  if (!copy) return;
  memcpy(copy, ptr, len); copy[len] = 0;
  if (!cvec_push(out, copy)) free(copy);
}
static char *vec_raw_join(StrVec *sv);
static int ev_expand(lua_State *L, const char *s, size_t n, StrVec *out, int fnidx);
static int ev_ref(lua_State *L, const char *s, size_t n, size_t *io,
                  StrVec *out, int fnidx) {
  /* s[*io] starts a ref: "${" or "$ENV{". Returns 1 when consumed. */
  size_t i = *io;
  int is_env = 0;
  size_t open_len = 2;
  if (i + 5 <= n && memcmp(s + i, "$ENV{", 5) == 0) { is_env = 1; open_len = 5; }
  else if (i + 2 > n || memcmp(s + i, "${", 2) != 0) return 0;
  size_t j = i + open_len;
  int depth = 1;
  size_t name_start = j;
  while (j < n && depth > 0) {
    if (j + 2 <= n && s[j] == '$' && s[j + 1] == '{') { depth++; j += 2; }
    else if (s[j] == '}') { depth--; j++; }
    else if (j + 5 <= n && memcmp(s + j, "$ENV{", 5) == 0) { depth++; j += 5; }
    else j++;
  }
  if (depth != 0) return 0;
  size_t name_end = j - 1;
  /* nested ref inside the name: expand it first */
  StrVec namev; memset(&namev, 0, sizeof namev);
  {
    size_t k = name_start;
    int nested = 0;
    size_t seg = name_start;
    while (k < name_end) {
      if ((k + 2 <= name_end && s[k] == '$' && s[k + 1] == '{') ||
          (k + 5 <= name_end && memcmp(s + k, "$ENV{", 5) == 0)) {
        ev_append(L, &namev, s + seg, k - seg);
        size_t kk = k;
        if (!ev_ref(L, s, name_end, &kk, &namev, fnidx)) { /* literal */ }
        else { k = kk; seg = k; nested = 1; continue; }
        k++;
      } else k++;
    }
    ev_append(L, &namev, s + seg, name_end - seg);
    (void)nested;
  }
  char *name = vec_raw_join(&namev);
  cvec_free_all(&namev);
  if (!name) name = xstrdup("");
  lua_pushvalue(L, fnidx + (is_env ? 1 : 0));
  lua_pushstring(L, name);
  lua_call(L, 1, 1);
  const char *val = lua_tostring(L, -1);
  if (val) ev_append(L, out, val, strlen(val));
  lua_pop(L, 1);
  free(name);
  *io = j;
  return 1;
}
static int ev_expand(lua_State *L, const char *s, size_t n, StrVec *out, int fnidx) {
  size_t i = 0, seg = 0;
  while (i < n) {
    if ((i + 2 <= n && s[i] == '$' && s[i + 1] == '{') ||
        (i + 5 <= n && memcmp(s + i, "$ENV{", 5) == 0)) {
      ev_append(L, out, s + seg, i - seg);
      size_t save = i;
      if (!ev_ref(L, s, n, &i, out, fnidx)) {
        /* unbalanced: literal tail */
        ev_append(L, out, s + save, n - save);
        return 1;
      }
      seg = i;
    } else i++;
  }
  ev_append(L, out, s + seg, n - seg);
  return 1;
}
static char *vec_raw_join(StrVec *sv) {
  size_t total = 0;
  for (size_t i = 0; i < sv->n; i++) total += strlen(sv->v[i]);
  char *out = (char *)malloc(total + 1);
  if (!out) return NULL;
  size_t off = 0;
  for (size_t i = 0; i < sv->n; i++) {
    size_t ln = strlen(sv->v[i]);
    memcpy(out + off, sv->v[i], ln); off += ln;
  }
  out[off] = 0;
  return out;
}
static int l_expand_vars(lua_State *L) {
  const char *s = luaL_optstring(L, 1, "");
  luaL_checktype(L, 2, LUA_TFUNCTION);
  int has_env = lua_type(L, 3) == LUA_TFUNCTION;
  size_t n = strlen(s);
  int has_ref = 0;
  for (size_t i = 0; i + 2 <= n; i++) {
    if (s[i] == '$' && s[i + 1] == '{') has_ref = 1;
    if (s[i] == '\002') has_ref = 1;
  }
  if (!has_ref) { lua_pushstring(L, s); return 1; }
  StrVec out; memset(&out, 0, sizeof out);
  int fnidx = 2;
  /* normalize stack so fnidx stays valid: args are at 1..top */
  ev_expand(L, s, n, &out, fnidx);
  (void)has_env;
  char *joined = vec_raw_join(&out);
  /* restore \002 to $ (parser escape), in place */
  if (joined) {
    for (char *q = joined; *q; q++) if (*q == '\002') *q = '$';
  }
  lua_pushstring(L, joined ? joined : "");
  free(joined);
  cvec_free_all(&out);
  return 1;
}
/* repl.resolve_name(scopes, name) -> value, index, present.
   Mirrors Lua _resolve_name/_read_at: walk scopes innermost-out,
   binary search each __cfake_hist entry list at the cutoff,
   cutoff drops to __cfake_entry after a function scope. */
static int l_resolve_name(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  const char *name = luaL_optstring(L, 2, "");
  lua_Integer nsc = 0;
#if LUA_VERSION_NUM >= 502
  nsc = (lua_Integer)lua_rawlen(L, 1);
#else
  nsc = (lua_Integer)lua_objlen(L, 1);
#endif
  double cutoff = 1e30;
  for (lua_Integer si = nsc; si >= 1; si--) {
    int base = lua_gettop(L);
    lua_rawgeti(L, 1, si);              /* +1 scope */
    lua_getfield(L, -1, "__cfake_hist"); /* +1 hist/nil */
    int found = 0;
    if (lua_type(L, -1) == LUA_TTABLE) {
      lua_pushstring(L, name);
      lua_gettable(L, -2);              /* +1 entry/nil */
      if (lua_type(L, -1) == LUA_TTABLE) {
        lua_getfield(L, -1, "s");       /* +1 s */
        lua_Integer cnt = 0;
#if LUA_VERSION_NUM >= 502
        cnt = (lua_Integer)lua_rawlen(L, -1);
#else
        cnt = (lua_Integer)lua_objlen(L, -1);
#endif
        lua_Integer lo = 1, hi = cnt, ans = 0;
        while (lo <= hi) {
          lua_Integer mid = lo + (hi - lo) / 2;
          lua_rawgeti(L, -1, mid);
          double sv = lua_tonumber(L, -1);
          lua_pop(L, 1);
          if (sv <= cutoff) { ans = mid; lo = mid + 1; } else hi = mid - 1;
        }
        if (ans > 0) {
          lua_pop(L, 1);                /* s */
          lua_getfield(L, -1, "v");     /* +1 v */
          lua_rawgeti(L, -1, ans);      /* +1 value */
          found = 1;
        }
      }
    }
    if (!found) {
      lua_settop(L, base);
      lua_rawgeti(L, 1, si);
      lua_getfield(L, -1, "__cfake_fn_scope");
      int isfn = lua_toboolean(L, -1);
      lua_pop(L, 1);
      if (isfn) {
        lua_getfield(L, -1, "__cfake_entry");
        cutoff = lua_tonumber(L, -1);
        lua_pop(L, 1);
      }
      lua_pop(L, 1); /* scope */
      continue;
    }
    /* stack: base, scope, hist, entry, v, value */
    lua_pushinteger(L, si);
    lua_pushboolean(L, 1);
    return 3;
  }
  lua_pushnil(L); lua_pushnil(L); lua_pushboolean(L, 0);
  return 3;
}
/* repl.hist_append(entry, seq, value) -> new length.
   Appends to entry.s / entry.v array parts in C. Entry shape is
   {s={seq...}, v={val...}} owned by Lua scope history. */
static int l_hist_append(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  lua_Integer seq = luaL_checkinteger(L, 2);
  lua_getfield(L, 1, "s");
  lua_Integer sn = 0;
#if LUA_VERSION_NUM >= 502
  sn = (lua_Integer)lua_rawlen(L, -1);
#else
  sn = (lua_Integer)lua_objlen(L, -1);
#endif
  lua_pushinteger(L, seq);
  lua_rawseti(L, -2, sn + 1);
  lua_pop(L, 1);
  lua_getfield(L, 1, "v");
  lua_Integer vn = 0;
#if LUA_VERSION_NUM >= 502
  vn = (lua_Integer)lua_rawlen(L, -1);
#else
  vn = (lua_Integer)lua_objlen(L, -1);
#endif
  lua_pushvalue(L, 3);
  lua_rawseti(L, -2, vn + 1);
  lua_pop(L, 1);
  lua_pushinteger(L, sn + 1);
  return 1;
}
static int l_strings_file(lua_State *L) {
  const char *p = luaL_optstring(L, 1, "");
  lua_Integer minlen = luaL_optinteger(L, 2, 0);
  lua_Integer maxlen = luaL_optinteger(L, 3, -1);
  lua_newtable(L);
  int fd = open(p, O_RDONLY);
  if (fd < 0) return 1;
  size_t cap = 65536, len = 0;
  char *data = (char *)malloc(cap);
  if (!data) { close(fd); return 1; }
  for (;;) {
    if (len == cap) { cap *= 2; char *nd = (char *)realloc(data, cap); if (!nd) { free(data); close(fd); lua_newtable(L); return 1; } data = nd; }
    ssize_t nr = read(fd, data + len, cap - len);
    if (nr < 0) { if (errno == EINTR) continue; break; }
    if (nr == 0) break;
    len += (size_t)nr;
  }
  close(fd);
  int tidx = lua_gettop(L);
  /* Upstream file(STRINGS): binary mode only when the data holds a
     NUL byte; otherwise text lines split on line endings (tabs and
     other controls stay inside the line). The old first-byte gate
     broke every text header not starting with A or @. */
  int binary_mode = 0;
  for (size_t i = 0; i < len; i++) if (data[i] == 0) { binary_mode = 1; break; }
  if (binary_mode) {
    size_t run_start = 0;
    for (size_t i = 0; i <= len; i++) {
      int printable = i < len && (unsigned char)data[i] >= 32 && (unsigned char)data[i] <= 126;
      if (!printable) {
        size_t rl = i - run_start;
        if (rl >= 4 && (lua_Integer)rl >= minlen && (maxlen < 0 || (lua_Integer)rl <= maxlen)) {
          lua_pushlstring(L, data + run_start, rl);
          lua_rawseti(L, tidx, (lua_Integer)lua_rawlen(L, tidx) + 1);
        }
        run_start = i + 1;
      }
    }
  } else {
    size_t ls = 0;
    for (size_t i = 0; i <= len; i++) {
      if (i == len || data[i] == '\n') {
        size_t le = i;
        if (le > ls && data[le - 1] == '\r') le--;
        size_t ll = le - ls;
        if ((lua_Integer)ll >= minlen && (maxlen < 0 || (lua_Integer)ll <= maxlen)) {
          lua_pushlstring(L, data + ls, ll);
          lua_rawseti(L, tidx, (lua_Integer)lua_rawlen(L, tidx) + 1);
        }
        ls = i + 1;
      }
    }
    /* a trailing chunk without a newline still counts as a line */
  }
  free(data);
  return 1;
}
static int l_pkg_config(lua_State *L) {
  Toolchain *tc = tc_of(L);
  const char *args = luaL_optstring(L, 1, "");
  int rc = 0; char *out = pkg_config_run(tc, args, &rc);
  lua_pushstring(L, out); lua_pushinteger(L, rc); return 2;
}
static int l_set_pkg_config(lua_State *L) {
  Toolchain *tc = tc_of(L);
  const char *exe = luaL_optstring(L, 1, "");
  toolchain_set_pkg_config(tc, exe);
  return 0;
}
static int l_get_pkg_config(lua_State *L) {
  Toolchain *tc = tc_of(L);
  lua_pushstring(L, toolchain_get_pkg_config(tc));
  return 1;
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
  lua_pushstring(L, toolchain_get_pkg_config(tc)); lua_setfield(L, -2, "PKG_CONFIG_EFFECTIVE");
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
/* ---- native hashes and UUIDs (no subprocess) ---- */
static int l_hash(lua_State *L) {
  const char *algo = luaL_optstring(L, 1, "");
  size_t len = 0;
  const unsigned char *data = (const unsigned char *)luaL_optlstring(L, 2, "", &len);
  unsigned char out[64];
  size_t olen = 0;
  static char hexbuf[129];
  size_t i;
  cfake_hash(algo, data, len, out, &olen);
  if (olen > 64) { lua_pushstring(L, ""); return 1; }
  for (i = 0; i < olen; i++) {
    static const char hd[] = "0123456789abcdef";
    hexbuf[2*i] = hd[out[i] >> 4];
    hexbuf[2*i+1] = hd[out[i] & 15];
  }
  hexbuf[2*olen] = 0;
  lua_pushstring(L, hexbuf);
  return 1;
}
static int hexval(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}
static int l_uuid(lua_State *L) {
  /* l_uuid(namespace, name, type): type SHA1 -> v5, MD5 -> v3.
     RFC 4122 name-based UUID over namespace bytes + name bytes. */
  const char *ns = luaL_optstring(L, 1, "");
  const char *name = luaL_optstring(L, 2, "");
  const char *type = luaL_optstring(L, 3, "SHA1");
  unsigned char nsb[16];
  unsigned char dig[64];
  size_t dlen = 0;
  int is_md5 = (strcmp(type, "MD5") == 0);
  static const char hd[] = "0123456789abcdef";
  char out[37];
  int nb = 0, i;
  /* parse the 16 hex bytes, ignoring dashes */
  for (i = 0; ns[i] && nb < 16; i++) {
    if (ns[i] == '-') continue;
    { int hi = hexval((unsigned char)ns[i]);
      int lo = (ns[i+1]) ? hexval((unsigned char)ns[i+1]) : -1;
      if (hi < 0 || lo < 0) break;
      nsb[nb++] = (unsigned char)((hi << 4) | lo);
      i++; }
  }
  if (nb != 16) { lua_pushstring(L, ""); return 1; }
  {
    size_t nlen = strlen(name);
    unsigned char *buf = (unsigned char *)malloc(16 + nlen);
    if (!buf) { lua_pushstring(L, ""); return 1; }
    memcpy(buf, nsb, 16);
    memcpy(buf + 16, name, nlen);
    if (is_md5) cfake_md5(buf, 16 + nlen, dig);
    else cfake_hash("sha1", buf, 16 + nlen, dig, &dlen);
    free(buf);
  }
  dig[6] = (unsigned char)((dig[6] & 0x0f) | (is_md5 ? 0x30 : 0x50));
  dig[8] = (unsigned char)((dig[8] & 0x3f) | 0x80);
  {
    int oi = 0;
    for (i = 0; i < 16; i++) {
      if (i == 4 || i == 6 || i == 8 || i == 10) out[oi++] = '-';
      out[oi++] = hd[dig[i] >> 4];
      out[oi++] = hd[dig[i] & 15];
    }
    out[oi] = 0;
  }
  lua_pushstring(L, out);
  return 1;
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
  Job **pp = (Job **)luaL_checkudata(L, 1, "cfake.job");
  if (*pp) { job_free(*pp); *pp = NULL; }
  return 0;
}
static Job *push_job(lua_State *L, Job *j) {
  if (!j) { lua_pushnil(L); return NULL; }
  Job **pp = (Job **)lua_newuserdata(L, sizeof(Job *));
  *pp = j;
  job_set_owned(j);
  luaL_getmetatable(L, "cfake.job");
  lua_setmetatable(L, -2);
  return j;
}
static Job *get_job(lua_State *L, int idx) {
  Job **pp = (Job **)luaL_checkudata(L, idx, "cfake.job");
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
  /* Do not free here. The same job userdata can back several
     futures (probe memo). job_wait is idempotent on a finished
     job. job_gc owns the free when the userdata is collected. */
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
static int l_job_maxrun(lua_State *L) {
  lua_pushinteger(L, job_running_max());
  return 1;
}
static int l_job_submitted(lua_State *L) {
  lua_pushinteger(L, job_submitted_count());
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
  if (!L) { fprintf(stderr, "cfake: error: cannot create Lua state\n"); return 1; }
  luaL_openlibs(L);
  /* Long configures allocate millions of short-lived strings and
     tables. The default incremental GC lets the heap grow far
     past the live set before collecting. Pin a tighter pause and
     step multiplier so peak RSS tracks the live set. */
  {
    const char *gp = getenv("CFAKE_GC_PAUSE");
    const char *gm = getenv("CFAKE_GC_STEPMUL");
    lua_gc(L, LUA_GCSETPAUSE, gp ? atoi(gp) : 110);
    lua_gc(L, LUA_GCSETSTEPMUL, gm ? atoi(gm) : 140);
  }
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
  lua_pushcfunction(L, l_set_pkg_config); lua_setfield(L, -2, "set_pkg_config");
  lua_pushcfunction(L, l_get_pkg_config); lua_setfield(L, -2, "get_pkg_config");
  lua_pushcfunction(L, l_now); lua_setfield(L, -2, "now");
  lua_pushcfunction(L, l_read_file); lua_setfield(L, -2, "read_file");
  lua_pushcfunction(L, l_write_file); lua_setfield(L, -2, "write_file");
  lua_pushcfunction(L, l_copy_file); lua_setfield(L, -2, "copy_file");
  lua_pushcfunction(L, l_find_files); lua_setfield(L, -2, "find_files");
  lua_pushcfunction(L, l_strings_file); lua_setfield(L, -2, "strings_file");
  lua_pushcfunction(L, l_genex_scan); lua_setfield(L, -2, "genex_scan");
  lua_pushcfunction(L, l_split_top); lua_setfield(L, -2, "split_top");
  lua_pushcfunction(L, l_path_is_prefix); lua_setfield(L, -2, "path_is_prefix");
  lua_pushcfunction(L, l_expand_vars); lua_setfield(L, -2, "expand_vars");
  lua_pushcfunction(L, l_resolve_name); lua_setfield(L, -2, "resolve_name");
  lua_pushcfunction(L, l_hist_append); lua_setfield(L, -2, "hist_append");
  lua_pushcfunction(L, l_realpath); lua_setfield(L, -2, "realpath");
  lua_pushcfunction(L, l_list_split); lua_setfield(L, -2, "list_split");
  lua_pushcfunction(L, l_list_join); lua_setfield(L, -2, "list_join");
  lua_pushcfunction(L, l_list_get); lua_setfield(L, -2, "list_get");
  lua_pushcfunction(L, l_list_len); lua_setfield(L, -2, "list_len");
  lua_pushcfunction(L, l_list_filter); lua_setfield(L, -2, "list_filter");
  lua_pushcfunction(L, l_list_remove_at); lua_setfield(L, -2, "list_remove_at");
  lua_pushcfunction(L, l_list_sort); lua_setfield(L, -2, "list_sort");
  lua_pushcfunction(L, l_th_new); lua_setfield(L, -2, "th_new");
  lua_pushcfunction(L, l_th_clone); lua_setfield(L, -2, "th_clone");
  lua_pushcfunction(L, l_th_flat); lua_setfield(L, -2, "th_flat");
  lua_pushcfunction(L, l_th_len); lua_setfield(L, -2, "th_len");
  lua_pushcfunction(L, l_th_get); lua_setfield(L, -2, "th_get");
  lua_pushcfunction(L, l_th_contains); lua_setfield(L, -2, "th_contains");
  lua_pushcfunction(L, l_th_find); lua_setfield(L, -2, "th_find");
  lua_pushcfunction(L, l_th_insert_elems); lua_setfield(L, -2, "th_insert_elems");
  lua_pushcfunction(L, l_th_append_elems); lua_setfield(L, -2, "th_append_elems");
  lua_pushcfunction(L, l_th_delete_at); lua_setfield(L, -2, "th_delete_at");
  lua_pushcfunction(L, l_th_remove_item); lua_setfield(L, -2, "th_remove_item");
  lua_pushcfunction(L, l_th_dedup); lua_setfield(L, -2, "th_dedup");
  lua_pushcfunction(L, l_th_elems); lua_setfield(L, -2, "th_elems");
  lua_pushcfunction(L, l_toolchain); lua_setfield(L, -2, "toolchain");
  lua_pushcfunction(L, l_execute); lua_setfield(L, -2, "execute");
  lua_pushcfunction(L, l_hash); lua_setfield(L, -2, "hash");
  lua_pushcfunction(L, l_uuid); lua_setfield(L, -2, "uuid");
  lua_pushcfunction(L, l_probe_compile_async); lua_setfield(L, -2, "probe_compile_async");
  lua_pushcfunction(L, l_probe_link_async); lua_setfield(L, -2, "probe_link_async");
  lua_pushcfunction(L, l_probe_flag_async); lua_setfield(L, -2, "probe_flag_async");
  lua_pushcfunction(L, l_pkg_config_async); lua_setfield(L, -2, "pkg_config_async");
  lua_pushcfunction(L, l_execute_async); lua_setfield(L, -2, "execute_async");
  lua_pushcfunction(L, l_job_wait); lua_setfield(L, -2, "job_wait");
  lua_pushcfunction(L, l_job_pending); lua_setfield(L, -2, "job_pending");
  lua_pushcfunction(L, l_job_limit_fn); lua_setfield(L, -2, "job_limit");
  lua_pushcfunction(L, l_job_maxrun); lua_setfield(L, -2, "job_maxrun");
  lua_pushcfunction(L, l_job_submitted); lua_setfield(L, -2, "job_submitted");
  lua_pushcfunction(L, l_job_drain); lua_setfield(L, -2, "job_drain");
  cfake_register_regex(L);
  lua_setglobal(L, "repl");
  { luaL_newmetatable(L, "cfake.job");
    lua_pushcfunction(L, job_gc); lua_setfield(L, -2, "__gc");
    lua_pop(L, 1); }
  { luaL_newmetatable(L, "cfake.thlist");
    lua_pushcfunction(L, th_gc); lua_setfield(L, -2, "__gc");
    lua_pushcfunction(L, l_th_flat); lua_setfield(L, -2, "__tostring");
    lua_pop(L, 1); }
  lua_pushstring(L, srcdir); lua_setglobal(L, "CFAKE_SRCDIR");
  lua_pushstring(L, builddir); lua_setglobal(L, "CFAKE_BUILDDIR");
  if (scriptfile) { lua_pushstring(L, scriptfile); lua_setglobal(L, "CFAKE_SCRIPT"); }
  resolve_exepath(argv0);
  lua_pushstring(L, g_argv0); lua_setglobal(L, "CFAKE_EXE_PATH");
  { const char *share = repl_share_dir(argv0);
    lua_pushstring(L, share); lua_setglobal(L, "CFAKE_SHARE");
    /* dev-tree convenience: ./modules next to the source tree, or the
       exe dir's sibling modules/ (cfake/cfake dev layout) */
    if (access("modules/GNUInstallDirs.cmake", 0) == 0) { lua_pushstring(L, "."); lua_setglobal(L, "CFAKE_SHARE"); }
    else {
      char _db[2048]; snprintf(_db, sizeof _db, "%s", g_argv0);
      char *_sl = strrchr(_db, '/');
      if (_sl) { *_sl = 0;
        char _mb[2400]; snprintf(_mb, sizeof _mb, "%s/modules/GNUInstallDirs.cmake", _db);
        if (access(_mb, 0) == 0) { lua_pushstring(L, _db); lua_setglobal(L, "CFAKE_SHARE"); }
      }
    } }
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
    /* -DNAME:TYPE=value form (mono btls: -DBTLS_ROOT:PATH=/x,
       -DCMAKE_INSTALL_PREFIX:PATH=): type sits between name and
       '='. Strip it from the name. The old suffix strip below only
       handled name=value:TYPE and truncated PATH values at the
       last colon, yielding empty. Both forms must work. */
    {
      char *tc2 = strchr(name, ':');
      if (tc2 && tc2[1]) {
        const char *types[] = {"BOOL","STRING","PATH","FILEPATH","NUMBER","INTERNAL",0};
        for (int t = 0; types[t]; t++) if (strcasecmp(tc2 + 1, types[t]) == 0) { *tc2 = 0; break; }
      }
    }
    /* strip :TYPE suffix from value if present: name=val:BOOL -> val */
    static char vbuf[2048]; snprintf(vbuf, sizeof vbuf, "%s", val);
    char *colon = strrchr(vbuf, ':');
    if (colon && colon[1]) {
      const char *types[] = {"BOOL","STRING","PATH","FILEPATH","NUMBER","INTERNAL",0};
      for (int t = 0; types[t]; t++) if (strcasecmp(colon + 1, types[t]) == 0) { *colon = 0; break; }
    }
    lua_pushstring(L, vbuf); lua_setfield(L, -2, name);
  }
  if (prefix_override) { lua_pushstring(L, prefix_override); lua_setfield(L, -2, "CMAKE_INSTALL_PREFIX"); }
  lua_setglobal(L, "CFAKE_DEFINES");
  /* Load the embedded evaluator (bin2c source bytes). Source text,
     not bytecode: LuaJIT rejects Lua 5.2 bytecode. */
  if (luaL_loadbuffer(L, (const char *)cfake_eval_lua, cfake_eval_lua_len, "cfake-eval") != 0 || lua_pcall(L, 0, 0, 0) != 0) {
    fprintf(stderr, "cfake: error in embedded eval.lua: %s\n", lua_tostring(L, -1));
    lua_close(L); return 1;
  }
  int rc = emit_all(L, tc, srcdir, builddir, list_mode, scriptfile);
  job_drain_all();
  lua_close(L);
  return rc;
}
