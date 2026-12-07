#ifndef PROBE_H
#define PROBE_H
typedef struct {
  char *cc;          /* full CC text, may contain spaces: "gcc -m32" */
  char *cxx;
  char *hostcc;
  char *hostcxx;
  char *cppflags;
  char *cflags;
  char *cxxflags;
  char *ldflags;
  char *cross_compile; /* e.g. "aarch64-linux-musl-" or "" */
  char *ar, *ranlib, *strip, *ld_tool, *nm_tool, *objcopy;
  char *pkg_config;    /* resolved program name */
  /* Target platform, derived only from the target compiler's own predefined macros
   * and -dumpmachine output. HOST_* describes HOSTCC/HOSTCXX the same way. */
  char *target_name;        /* CMAKE_SYSTEM_NAME spelling, e.g. Linux/FreeBSD/Darwin */
  char *target_processor;   /* CMAKE_SYSTEM_PROCESSOR spelling */
  char *target_triplet;     /* compiler -dumpmachine, may be NULL/empty */
  char *host_name;          /* CMAKE_HOST_SYSTEM_NAME spelling */
  char *host_processor;     /* CMAKE_HOST_SYSTEM_PROCESSOR spelling */
  char *host_triplet;       /* HOSTCC -dumpmachine, may be NULL/empty */
  char *target_macros;      /* raw relevant -dM lines for debugging, may be NULL */
  char *host_macros;
  char *build_dir;
  char *probe_dir;     /* build_dir/CMakeFiles/probes */
  int verbose;
} Toolchain;
Toolchain *toolchain_from_env(const char *build_dir);
void toolchain_free(Toolchain *tc);
int probe_compile(Toolchain *tc, int is_cxx, const char *code, const char *extra_flags);
int probe_link(Toolchain *tc, int is_cxx, const char *code, const char *libs);
int probe_flag_ok(Toolchain *tc, int is_cxx, const char *flag);
char *probe_run(Toolchain *tc, const char *const *argv, int *rc);
/* Run compiler -dM -E with user CPPFLAGS/CFLAGS (target) or without (host).
   Returns a malloc'd copy of stdout (macro dump), or NULL on failure. */
char *compiler_predefined_macros(const char *compiler, const char *cppflags, const char *cflags);
char *compiler_dumpmachine(const char *compiler);
void derive_platform_from_macros(const char *macro_dump, char **system_name, char **processor);
char *pkg_config_run(Toolchain *tc, const char *args, int *rc);
int is_cross(Toolchain *tc);
char *split_first_word(const char *s);
#endif
