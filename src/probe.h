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
char *pkg_config_run(Toolchain *tc, const char *args, int *rc);
int is_cross(Toolchain *tc);
char *split_first_word(const char *s);
#endif
