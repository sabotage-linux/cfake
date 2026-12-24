#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* fakecc: a stub gcc/g++ driver for comparing cmake frontends.

   REAL_CC names the real compiler to pass through to (default /bin/gcc
   for fakecc and /bin/g++ for fake++; whitespace-separated words are
   allowed).  With FAKE_CC unset or empty the wrapper simply runs that
   real compiler, so cmake configure-time feature probes see the real
   toolchain.  With FAKE_CC set it forwards metadata and preprocess
   queries to REAL_CC and hijacks -c/-S and link steps to plant fake
   outputs.  For -c the output .o contains the full command line. */

static const char *base_name(const char *p) {
  const char *s = strrchr(p, '/');
  return s ? s + 1 : p;
}

static int has_cxx_name(const char *argv0) {
  const char *b = base_name(argv0 ? argv0 : "");
  return strstr(b, "++") != NULL;
}

static void exec_real(const char *real, int argc, char **argv) {
  char *copy = strdup(real);
  if (!copy) { perror("strdup"); _exit(127); }
  char **nargv = malloc((size_t)(argc + strlen(real) + 4) * sizeof(char *));
  if (!nargv) { perror("malloc"); _exit(127); }
  int n = 0;
  char *p = copy;
  while (*p) {
    while (*p == ' ' || *p == '\t') p++;
    if (!*p) break;
    nargv[n++] = p;
    while (*p && *p != ' ' && *p != '\t') p++;
    if (*p) *p++ = 0;
  }
  if (n == 0) { fprintf(stderr, "fakecc: empty REAL_CC\n"); _exit(127); }
  for (int i = 1; i < argc; i++) nargv[n++] = argv[i];
  nargv[n] = NULL;
  execvp(nargv[0], nargv);
  perror(nargv[0]);
  _exit(127);
}

static char *join_argv(int argc, char **argv) {
  size_t len = 2;
  for (int i = 0; i < argc; i++) len += strlen(argv[i]) + 1;
  char *s = malloc(len);
  if (!s) return NULL;
  char *p = s;
  for (int i = 0; i < argc; i++) {
    if (i) *p++ = ' ';
    size_t n = strlen(argv[i]);
    memcpy(p, argv[i], n);
    p += n;
  }
  *p++ = '\n';
  *p = 0;
  return s;
}

static int write_file(const char *path, const char *text, mode_t mode) {
  FILE *f;
  if (!path || strcmp(path, "-") == 0) f = stdout;
  else f = fopen(path, "wb");
  if (!f) { perror(path); return 1; }
  if (fputs(text, f) == EOF) { perror(path ? path : "stdout"); fclose(f); return 1; }
  if (f != stdout) {
    if (fclose(f) != 0) { perror(path); return 1; }
    if (mode && chmod(path, mode) != 0) { perror(path); return 1; }
  }
  return 0;
}

static char *default_output(const char *source, const char *suffix) {
  const char *b = (source && strcmp(source, "-") != 0) ? base_name(source) : "a";
  const char *dot = strrchr(b, '.');
  size_t n = (dot && dot != b) ? (size_t)(dot - b) : strlen(b);
  char *r = malloc(n + strlen(suffix) + 1);
  if (!r) return NULL;
  memcpy(r, b, n);
  strcpy(r + n, suffix);
  return r;
}

typedef struct {
  int compile_only;
  int assembly;
  int preprocess;
  int dump_macros;
  int deps_only;
  int query;
  int verbose;
  const char *out;
  const char *source;
  const char *depfile;
  const char *dep_target;
} Args;

static int take_value(const char *a) {
  static const char *const opts[] = {
    "-I", "-isystem", "-iquote", "-idirafter", "-include", "-imacros",
    "-D", "-U", "-L", "-l", "-MF", "-MT", "-MQ", "-isysroot", "--sysroot",
    "-Xlinker", "-Xpreprocessor", "-Xassembler", "-B", "-x", NULL
  };
  for (int i = 0; opts[i]; i++)
    if (strcmp(a, opts[i]) == 0) return 1;
  return 0;
}

int main(int argc, char **argv) {
  const char *fake_cc = getenv("FAKE_CC");
  const char *real_cc = getenv("REAL_CC");
  if (real_cc == NULL || !*real_cc)
    real_cc = has_cxx_name(argv[0]) ? "/bin/g++" : "/bin/gcc";

  if (fake_cc == NULL || !*fake_cc)
    exec_real(real_cc, argc, argv);

  Args ar;
  memset(&ar, 0, sizeof ar);

  for (int i = 1; i < argc; i++) {
    const char *a = argv[i];
    if (!strcmp(a, "-o")) {
      if (i + 1 < argc) ar.out = argv[++i];
      continue;
    }
    if (!strncmp(a, "-o", 2) && a[2]) { ar.out = a + 2; continue; }
    if (!strcmp(a, "-MF")) {
      if (i + 1 < argc) ar.depfile = argv[++i];
      continue;
    }
    if (!strncmp(a, "-MF", 3) && a[3]) { ar.depfile = a + 3; continue; }
    if (!strcmp(a, "-MT") || !strcmp(a, "-MQ")) {
      if (i + 1 < argc) ar.dep_target = argv[++i];
      continue;
    }
    if ((!strncmp(a, "-MT", 3) || !strncmp(a, "-MQ", 3)) && a[3]) {
      ar.dep_target = a + 3;
      continue;
    }
    if (!strcmp(a, "-x")) {
      if (i + 1 < argc) i++;
      continue;
    }
    if (!strncmp(a, "-x", 2) && a[2]) continue;
    if (take_value(a)) { if (i + 1 < argc) i++; continue; }
    if (!strcmp(a, "-c")) { ar.compile_only = 1; continue; }
    if (!strcmp(a, "-S")) { ar.assembly = 1; continue; }
    if (!strcmp(a, "-E")) { ar.preprocess = 1; continue; }
    if (!strcmp(a, "-dM")) { ar.dump_macros = 1; continue; }
    if (!strcmp(a, "-M") || !strcmp(a, "-MM")) { ar.deps_only = 1; continue; }
    if (!strcmp(a, "-dumpmachine") || !strcmp(a, "-dumpversion") ||
        !strcmp(a, "-dumpfullversion") || !strcmp(a, "--version") ||
        !strcmp(a, "-version") || !strcmp(a, "-print-sysroot") ||
        !strcmp(a, "-print-search-dirs") || !strcmp(a, "-print-multiarch") ||
        !strcmp(a, "-print-multi-directory") ||
        !strncmp(a, "-print-file-name=", 16) || !strncmp(a, "-print-", 7) ||
        !strcmp(a, "-###")) { ar.query = 1; continue; }
    if (!strcmp(a, "-v")) { ar.verbose = 1; continue; }
    if (a[0] != '-' || !strcmp(a, "-")) ar.source = a;
  }

  if (ar.preprocess || ar.dump_macros || ar.deps_only || ar.query)
    exec_real(real_cc, argc, argv);
  if (!ar.compile_only && !ar.assembly && ar.verbose && !ar.source && !ar.out)
    exec_real(real_cc, argc, argv);

  if (ar.compile_only || ar.assembly) {
    char *own = NULL;
    const char *path = ar.out;
    if (!path) {
      own = default_output(ar.source, ar.compile_only ? ".o" : ".s");
      if (!own) return 1;
      path = own;
    }
    if (ar.depfile && strcmp(ar.depfile, "-") != 0) {
      const char *tgt = ar.dep_target ? ar.dep_target : path;
      const char *src = ar.source ? ar.source : "";
      size_t n = strlen(tgt) + strlen(src) + 4;
      char *dep = malloc(n);
      if (dep) {
        snprintf(dep, n, "%s: %s\n", tgt, src);
        write_file(ar.depfile, dep, 0);
        free(dep);
      }
    }
    char *cmdline = join_argv(argc, argv);
    int rc = cmdline ? write_file(path, cmdline, 0) : 1;
    free(cmdline);
    free(own);
    return rc;
  }

  /* Link step: produce an executable shell script with the link command
     line instead of running a real linker.  If the fake binary is run
     later during the build it touches any requested output files so
     generated-file rules keep making progress. */
  {
    static const char stub[] =
      "#!/bin/sh\n"
      "# %s"
      "# fakecc linked-tool stub: touch output files and return success\n"
      "out=\n"
      "json=\n"
      "touchout() {\n"
      "  [ -n \"$1\" ] || return 0\n"
      "  mkdir -p \"$(dirname \"$1\")\" 2>/dev/null || :\n"
      "  : > \"$1\"\n"
      "}\n"
      "scan() {\n"
      "  while [ $# -gt 0 ]; do\n"
      "    a=$1; shift\n"
      "    case $a in\n"
      "      @*)\n"
      "        f=${a#@}\n"
      "        if [ -f \"$f\" ]; then\n"
      "          while IFS= read -r line || [ -n \"$line\" ]; do\n"
      "            case $line in\n"
      "              -o|--output) IFS= read -r out || : ;;\n"
      "              --output=*|-o=*) out=${line#*=} ;;\n"
      "              -qm) IFS= read -r p || :; touchout \"$p\" ;;\n"
      "              -qm=*) touchout \"${line#*=}\" ;;\n"
      "              --output-json) json=1 ;;\n"
      "              --output-file-path|--timestamp-file-path|--output-file)\n"
      "                IFS= read -r p || :; touchout \"$p\" ;;\n"
      "              --output-file-path=*|--timestamp-file-path=*|--output-file=*)\n"
      "                touchout \"${line#*=}\" ;;\n"
      "              --output-directory-path|--output-directory)\n"
      "                IFS= read -r p || :; mkdir -p \"$p\" 2>/dev/null || : ;;\n"
      "              --output-directory-path=*|--output-directory=*)\n"
      "                mkdir -p \"${line#*=}\" 2>/dev/null || : ;;\n"
      "              --generate-qmltypes)\n"
      "                IFS= read -r p || :; touchout \"$p\" ;;\n"
      "              --generate-qmltypes=*)\n"
      "                touchout \"${line#*=}\" ;;\n"
      "            esac\n"
      "          done < \"$f\"\n"
      "        fi ;;\n"
      "      -o|--output) [ $# -gt 0 ] && out=$1 && shift ;;\n"
      "      --output=*|-o=*) out=${a#*=} ;;\n"
      "      -qm) [ $# -gt 0 ] && { touchout \"$1\"; shift; } ;;\n"
      "      -qm=*) touchout \"${a#*=}\" ;;\n"
      "      --output-json) json=1 ;;\n"
      "      --output-file-path|--timestamp-file-path|--output-file)\n"
      "        [ $# -gt 0 ] && { touchout \"$1\"; shift; } ;;\n"
      "      --output-file-path=*|--timestamp-file-path=*|--output-file=*)\n"
      "        touchout \"${a#*=}\" ;;\n"
      "      --output-directory-path|--output-directory)\n"
      "        [ $# -gt 0 ] && { mkdir -p \"$1\" 2>/dev/null || :; shift; } ;;\n"
      "      --output-directory-path=*|--output-directory=*)\n"
      "        mkdir -p \"${a#*=}\" 2>/dev/null || : ;;\n"
      "      --generate-qmltypes)\n"
      "        [ $# -gt 0 ] && { touchout \"$1\"; shift; } ;;\n"
      "      --generate-qmltypes=*)\n"
      "        touchout \"${a#*=}\" ;;\n"
      "    esac\n"
      "  done\n"
      "}\n"
      "scan \"$@\"\n"
      "syncqt_scan() {\n"
      "  sdir=\n"
      "  idir=\n"
      "  mod=\n"
      "  while [ $# -gt 0 ]; do\n"
      "    a=$1; shift\n"
      "    case $a in\n"
      "      @*)\n"
      "        f=${a#@}\n"
      "        if [ -f \"$f\" ]; then\n"
      "          while IFS= read -r line || [ -n \"$line\" ]; do\n"
      "            case $line in\n"
      "              -module) IFS= read -r mod || mod= ;;\n"
      "              -stagingDir)\n"
      "                IFS= read -r sdir || sdir= ;;\n"
      "              -includeDir)\n"
      "                IFS= read -r idir || idir= ;;\n"
      "              -privateIncludeDir|-qpaIncludeDir|-rhiIncludeDir|-ssgIncludeDir)\n"
      "                IFS= read -r p || p=; [ -n \"$p\" ] && mkdir -p \"$p\" 2>/dev/null || : ;;\n"
      "              -versionScript)\n"
      "                IFS= read -r p || p=; [ -n \"$p\" ] && touchout \"$p\" ;;\n"
      "            esac\n"
      "          done < \"$f\"\n"
      "        fi ;;\n"
      "    esac\n"
      "  done\n"
      "  [ -n \"$sdir\" ] && mkdir -p \"$sdir\" 2>/dev/null || :\n"
      "  [ -n \"$idir\" ] && mkdir -p \"$idir\" 2>/dev/null || :\n"
      "  [ -n \"$idir\" ] && [ -n \"$mod\" ] && mkdir -p \"$idir/$mod\" 2>/dev/null || :\n"
      "}\n"
      "b=$(basename \"$0\")\n"
      "if [ \"$b\" = syncqt ]; then\n"
      "  syncqt_scan \"$@\"\n"
      "fi\n"
      "if [ \"$b\" = qlalr ]; then\n"
      "  for a in \"$@\"; do\n"
      "    case $a in\n"
      "      *.g)\n"
      "        stem=${a##*/}\n"
      "        stem=${stem%%.g}\n"
      "        touchout \"${stem}grammar.cpp\"\n"
      "        touchout \"${stem}grammar_p.h\"\n"
      "        touchout \"${stem}parser.cpp\"\n"
      "        touchout \"${stem}parser_p.h\" ;;\n"
      "    esac\n"
      "  done\n"
      "fi\n"
      "if [ \"$b\" = qvkgen ]; then\n"
      "  if [ $# -ge 3 ]; then\n"
      "    touchout \"$3.h\"\n"
      "    touchout \"$3_p.h\"\n"
      "    touchout \"$3_p.cpp\"\n"
      "  fi\n"
      "fi\n"
      "if [ -n \"$out\" ]; then\n"
      "  touchout \"$out\"\n"
      "  [ -n \"$json\" ] && touchout \"$out.json\"\n"
      "fi\n"
      "exit 0\n";
    const char *path = ar.out ? ar.out : "a.out";
    char *cmdline = join_argv(argc, argv);
    if (!cmdline) return 1;
    size_t cap = strlen(cmdline) + strlen(stub) + 32;
    char *script = malloc(cap);
    if (!script) { free(cmdline); return 1; }
    snprintf(script, cap, stub, cmdline);
    int rc = write_file(path, script, 0755);
    free(script);
    free(cmdline);
    return rc;
  }
}
