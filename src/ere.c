#define _DEFAULT_SOURCE 1
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <regex.h>
#include <lua.h>
#include <lauxlib.h>
#include "ere.h"

/* POSIX ERE engine for CMake MATCHES, REGEX MATCH, and REGEX REPLACE.
   The Lua-pattern translation cannot express ERE classes with a
   backslash member, alternation, or greedy backtracking. This module
   compiles the ERE with regcomp and reports the whole match plus up
   to nine capture groups. CMake semantics: an uncompilable pattern
   matches nothing. POSIX leftmost-longest applies. */

typedef struct {
  regex_t re;
  int compiled;
} EreProg;

/* Pattern cache: regcomp dominates ere_find/ere_replace call cost
   when Qt repeats the same MATCHES patterns per source file.
   256 direct-mapped slots keyed by FNV-1a hash of the pattern. */
#define ERE_CACHE_SIZE 256
typedef struct { char *pat; regex_t re; int compiled; } EreSlot;
static EreSlot g_ere_cache[ERE_CACHE_SIZE];
static unsigned ere_hash(const char *s) {
  unsigned h = 2166136261u;
  while (*s) { h ^= (unsigned char)*s++; h *= 16777619u; }
  return h;
}
static regex_t *ere_get_compiled(const char *pattern, int *compiled_out) {
  unsigned slot = ere_hash(pattern) & (ERE_CACHE_SIZE - 1);
  EreSlot *e = &g_ere_cache[slot];
  if (e->pat && strcmp(e->pat, pattern) == 0) {
    *compiled_out = e->compiled;
    return e->compiled ? &e->re : NULL;
  }
  if (e->pat) { if (e->compiled) regfree(&e->re); free(e->pat); e->pat = NULL; e->compiled = 0; }
  size_t n = strlen(pattern) + 1;
  e->pat = (char *)malloc(n);
  if (!e->pat) { *compiled_out = 0; return NULL; }
  memcpy(e->pat, pattern, n);
  e->compiled = regcomp(&e->re, pattern, REG_EXTENDED) == 0;
  *compiled_out = e->compiled;
  return e->compiled ? &e->re : NULL;
}

static void ere_free(void *p) {
  EreProg *pr = (EreProg *)p;
  if (pr && pr->compiled) regfree(&pr->re);
  free(pr);
}

/* repl.sync_ere_find(subject, pattern, start1based)
   -> matched(bool), a(start,1based or -1), b(end,1based inclusive or -1),
      cap0, cap1..cap9
   start is a 1-based byte offset. Return -1 for a and b on no match. */
static int l_ere_find(lua_State *L) {
  const char *subject = luaL_optstring(L, 1, "");
  const char *pattern = luaL_optstring(L, 2, "");
  lua_Integer start = luaL_optinteger(L, 3, 1);
  size_t slen = strlen(subject);
  if (start < 1) start = 1;
  if (start > (lua_Integer)slen + 1) start = (lua_Integer)slen + 1;
  int compiled = 0;
  regex_t *rep = ere_get_compiled(pattern, &compiled);
  regex_t *re = rep;
  int matched = 0;
  long a = -1, b = -1;
  regmatch_t m[10];
  memset(m, 0, sizeof m);
  if (compiled) {
    int eflags = (start > 1) ? REG_NOTBOL : 0;
    int rc = regexec(re, subject + (size_t)(start - 1), 10, m, eflags);
    if (rc == 0) {
      matched = 1;
      long base = (long)(start - 1);
      a = base + (long)m[0].rm_so + 1;
      b = base + (long)m[0].rm_eo;
      if (m[0].rm_so == m[0].rm_eo) b = a - 1;
    }
    /* cached: no free */
  }
  lua_pushboolean(L, matched);
  lua_pushinteger(L, a);
  lua_pushinteger(L, b);
  if (matched && a >= 1)
    lua_pushlstring(L, subject + (a - 1), (size_t)(b - a + 1));
  else lua_pushstring(L, "");
  for (int i = 1; i <= 9; i++) {
    if (matched && m[i].rm_so >= 0 && m[i].rm_eo >= m[i].rm_so) {
      long base = (long)(start - 1);
      lua_pushlstring(L, subject + base + (long)m[i].rm_so,
                      (size_t)(m[i].rm_eo - m[i].rm_so));
    } else lua_pushstring(L, "");
  }
  return 13;
}


/* Literal fast path for REGEX REPLACE. A one-byte pattern that is
   not regex syntax and a replacement with no backslash escapes
   substitute by plain search. Escaper patterns (& " ' < >) hit
   this path. Replacement semantics stay identical to the generic
   loop for these inputs: global, non-overlapping, left to right. */
static int ere_lit_char_ok(unsigned char c) {
  return c != '.' && c != '[' && c != ']' && c != '(' && c != ')' &&
         c != '{' && c != '}' && c != '^' && c != '$' && c != '*' &&
         c != '+' && c != '?' && c != '|' && c != '\\';
}
static int ere_repl_plain_ok(const char *r) {
  for (; *r; r++) if (*r == '\\') return 0;
  return 1;
}
static int l_ere_replace_literal(lua_State *L, const char *subject, size_t slen,
                                 char need, const char *repl, size_t rlen) {
  size_t cap = slen + 64, len = 0;
  char *out = (char *)malloc(cap);
  if (!out) { lua_pushstring(L, subject); return 1; }
  const char *p = subject;
  const char *end = subject + slen;
  while (p < end) {
    const char *hit = memchr(p, need, (size_t)(end - p));
    if (!hit) break;
    size_t pre = (size_t)(hit - p);
    if (len + pre + rlen + 1 > cap) {
      while (len + pre + rlen + 1 > cap) cap *= 2;
      char *nb = (char *)realloc(out, cap);
      if (!nb) { free(out); lua_pushstring(L, subject); return 1; }
      out = nb;
    }
    memcpy(out + len, p, pre); len += pre;
    if (rlen) memcpy(out + len, repl, rlen);
    len += rlen;
    p = hit + 1;
  }
  size_t tail = (size_t)(end - p);
  if (len + tail + 1 > cap) {
    while (len + tail + 1 > cap) cap *= 2;
    char *nb = (char *)realloc(out, cap);
    if (!nb) { free(out); lua_pushstring(L, subject); return 1; }
    out = nb;
  }
  memcpy(out + len, p, tail); len += tail;
  out[len] = 0;
  lua_pushstring(L, out);
  free(out);
  return 1;
}

/* repl.sync_ere_replace(subject, pattern, replacement)
   -> result string. Replacement handles \1..\9 and \0. POSIX
   global substitution with empty-match advance. */
static int l_ere_replace(lua_State *L) {
  const char *subject = luaL_optstring(L, 1, "");
  const char *pattern = luaL_optstring(L, 2, "");
  const char *repl = luaL_optstring(L, 3, "");
  size_t slen = strlen(subject);
  if (pattern[0] && !pattern[1] && ere_lit_char_ok((unsigned char)pattern[0]) &&
      ere_repl_plain_ok(repl)) {
    return l_ere_replace_literal(L, subject, slen, pattern[0], repl, strlen(repl));
  }
  int compiled_r = 0;
  regex_t *re = ere_get_compiled(pattern, &compiled_r);
  if (!compiled_r) { lua_pushstring(L, subject); return 1; }
  size_t cap = slen + 64, len = 0;
  char *out = (char *)malloc(cap);
  if (!out) { lua_pushstring(L, subject); return 1; }
  out[0] = 0;
  const char *p = subject;
  size_t remain = slen;
  int guard = 0;
  while (remain > 0 || guard == 0) {
    if (++guard > 100000) break;
    regmatch_t m[10];
    int rc = regexec(re, p, 10, m, (p == subject) ? 0 : REG_NOTBOL);
    if (rc != 0) break;
    size_t pre = (size_t)m[0].rm_so;
    size_t mlen = (size_t)(m[0].rm_eo - m[0].rm_so);
    /* append literal prefix */
    if (len + pre + 1 > cap) { while (len + pre + 1 > cap) cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
    memcpy(out + len, p, pre); len += pre; out[len] = 0;
    /* render replacement */
    for (const char *r = repl; *r; r++) {
      if (*r == '\\' && r[1] >= '0' && r[1] <= '9') {
        int g = r[1] - '0';
        const char *gs = ""; size_t gl = 0;
        if (g == 0) { gs = p + m[0].rm_so; gl = mlen; }
        else if (g >= 1 && g <= 9 && m[g].rm_so >= 0) { gs = p + m[g].rm_so; gl = (size_t)(m[g].rm_eo - m[g].rm_so); }
        if (len + gl + 1 > cap) { while (len + gl + 1 > cap) cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
        memcpy(out + len, gs, gl); len += gl; out[len] = 0;
        r++;
      } else if (*r == '\\' && r[1]) {
        if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
        out[len++] = r[1]; out[len] = 0; r++;
      } else {
        if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
        out[len++] = *r; out[len] = 0;
      }
    }
    if (mlen == 0) {
      if (pre >= remain) break;
      if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
      out[len++] = p[pre]; out[len] = 0;
      p += pre + 1; remain -= pre + 1;
      if (remain == 0) break;
    } else {
      p += m[0].rm_eo; remain -= (size_t)m[0].rm_eo;
    }
    if (remain == 0) {
      /* one final empty-match attempt at the end */
      regmatch_t m2[10];
      if (regexec(re, "", 10, m2, 0) == 0 && m2[0].rm_so == 0 && m2[0].rm_eo == 0) {
        for (const char *r = repl; *r; r++) {
          if (*r == '\\' && r[1] == '0') {
            if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
            r++;
          } else if (*r == '\\' && r[1]) {
            if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
            out[len++] = r[1]; out[len] = 0; r++;
          } else {
            if (len + 2 > cap) { cap *= 2; out = (char *)realloc(out, cap); if (!out) { lua_pushstring(L, subject); return 1; } }
            out[len++] = *r; out[len] = 0;
          }
        }
      }
      break;
    }
  }
  if (len + remain + 1 > cap) { while (len + remain + 1 > cap) cap *= 2; char *nb = (char *)realloc(out, cap); if (!nb) { free(out); lua_pushstring(L, subject); return 1; } out = nb; }
  memcpy(out + len, p, remain); len += remain; out[len] = 0;
  lua_pushstring(L, out);
  free(out);
  return 1;
}

void cfake_register_regex(lua_State *L) {
  lua_pushcfunction(L, l_ere_find); lua_setfield(L, -2, "ere_find");
  lua_pushcfunction(L, l_ere_replace); lua_setfield(L, -2, "ere_replace");
}
