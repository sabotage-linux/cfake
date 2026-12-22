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
  char *pkg_config;    /* resolved program name from env/PATH */
  char *pkg_config_override; /* CMake PKG_CONFIG_EXECUTABLE, if set */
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

/* Parallel job pool: the Lua thread queues work (probe compiles/links,
   pkg-config calls, execute_process commands) and the C side runs at most
   job_limit children at once. Each probe gets its own workdir under
   probe_dir so concurrent probes cannot clobber each other. Results are
   collected with job_wait/job_wait_any; stdout/stderr are captured to
   per-job files, never through shared static buffers. */
typedef struct Job Job;
enum { JOB_PROBE_COMPILE = 1, JOB_PROBE_LINK = 2, JOB_PROBE_FLAG = 3, JOB_PKGCONFIG = 4, JOB_EXECUTE = 5 };
int job_limit(void);
Job *job_submit_probe_compile(Toolchain *tc, int is_cxx, const char *code, const char *extra);
Job *job_submit_probe_link(Toolchain *tc, int is_cxx, const char *code, const char *libs);
Job *job_submit_probe_flag(Toolchain *tc, int is_cxx, const char *flag);
Job *job_submit_pkgconfig(Toolchain *tc, const char *args);
Job *job_submit_command(const char *cmd);
/* Block until this job finishes. Returns malloc'd stdout (caller frees),
   sets *rc and optionally *err (malloc'd stderr, caller frees). */
char *job_wait(Job *j, int *rc, char **err_out);
int job_done(Job *j);
int job_id(Job *j);
void job_set_owned(Job *j);
int job_owned(Job *j);
void job_free(Job *j);
int job_pending_count(void);
int job_running_max(void);
int job_submitted_count(void);
void job_drain_all(void);
char *probe_run(Toolchain *tc, const char *const *argv, int *rc);
/* Run compiler -dM -E with user CPPFLAGS/CFLAGS (target) or without (host).
   Returns a malloc'd copy of stdout (macro dump), or NULL on failure. */
char *compiler_predefined_macros(const char *compiler, const char *cppflags, const char *cflags);
char *compiler_dumpmachine(const char *compiler);
void derive_platform_from_macros(const char *macro_dump, char **system_name, char **processor);
void toolchain_set_pkg_config(Toolchain *tc, const char *exe);
const char *toolchain_get_pkg_config(Toolchain *tc);
char *pkg_config_run(Toolchain *tc, const char *args, int *rc);
int is_cross(Toolchain *tc);
#endif
