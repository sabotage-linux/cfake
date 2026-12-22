cfake
=====

Drop-in cmake replacement. C + Lua (vendored Lua 5.2.4 for development;
the release build links system Lua, see Makefile USE_SYSTEM_LUA=1).
The evaluator eval.lua is embedded into the binary at build time
by a HOSTCC-built bin2c tool as source bytes. No file lookup and
no /proc/self/exe tricks at run time.
It evaluates CMakeLists.txt scripts and generates config.mak plus a
standalone GNU Makefile. The generated Makefile never calls cfake.

Build (plain GNU make, no network, no generated files):
  make -C cfake
  make -C cfake install PREFIX=/usr/local DESTDIR=/tmp/stage
System-Lua build:
  make -C cfake USE_SYSTEM_LUA=1 LUA_CFLAGS=... LUA_LIBS=...
LuaJIT build (see memory note below):
  make -C cfake USE_LUAJIT=1 LUAJIT_CFLAGS=... LUAJIT_LIBS=...

Lua engines and memory (measured on a full qt6 configure):
Default engine is vendored Lua 5.2. A full qt6 configure
(basic search mode) takes about 110 s wall on the test
machine with peak RSS near 750 MB. System Lua 5.2 release
builds measure in the same band.
LuaJIT needs more RAM for large projects. Use LuaJIT only
on a machine with more than 16 GB RAM. The shipped GC values
stay at pause 110 and step multiplier 140. Small projects
under a few hundred targets fit either engine in a few
hundred MB.

Use (recipe compatible; every -DCMAKE_WHATEVER is parsed):
  cfake [options] [source-dir]
  cfake -S <src> -B <build> -DNAME=value ...
  cfake --prefix=<dir> ...   (alias for -DCMAKE_INSTALL_PREFIX)
Options -Wno-dev, -G <gen>, --trace etc. are accepted and ignored.

Knob listing (ccmake-like):
  cfake --list-vars [-DNAME=value ...] [source-dir]
  cfake -L ...            (alias; --list-cache also accepted)
Evaluates the project exactly like a configure run (probes included),
writes no build files, and prints one TSV line per knob:
  NAME<TAB>TYPE<TAB>VALUE<TAB>KIND<TAB>DOC
TYPE is BOOL/STRING/PATH/... VALUE is the effective value (your -D wins,
then the project default). KIND is option (option()), dependent
(cmake_dependent_option(), with "[if: <condition>]" appended to DOC),
cache (set(... CACHE ...)), define (only from your -D), or builtin
(cfake's own CMAKE_* knobs).
Options with a known set of accepted values append " [a, b, ...]"
to the DOC field. The set comes from set_property(CACHE .. PROPERTY
STRINGS ..), from upstream hardcoded lists (CMAKE_BUILD_TYPE), from
STREQUAL comparisons against literals seen during evaluation, and
from BOOL type (ON, OFF). Note CMAKE_BUILD_TYPE only names the
per-config flag variables here; it injects no flags by design.
So for a project like llama.cpp,
GGML_AVX_VNNI shows up with its default and help text, ready to pass
as -DGGML_AVX_VNNI=ON/OFF.
Default prefix is /usr/local (autoconf rule). Empty -DCMAKE_INSTALL_PREFIX=
stays empty (sabotage empty-prefix rule). "/." and "/" normalize to empty.

Toolchain comes only from the environment (blog5):
  CC CXX HOSTCC HOSTCXX CPPFLAGS CFLAGS CXXFLAGS LDFLAGS
  CROSS_COMPILE AR RANLIB STRIP LD NM OBJCOPY
  PKG_CONFIG PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR
CC/CXX may be multi-word ("triplet-gcc -L/root/lib -isystem /root/include").
CMAKE_BUILD_TYPE is kept as a variable but adds no flags; optimization is
whatever CFLAGS/CXXFLAGS say. No toolchain file exists. Probes compile or
link test code with CC/CPPFLAGS/CFLAGS/LDFLAGS; they never run a target
binary and never scan the host filesystem for headers or libraries.
find_package uses package-specific Find modules/config files. With
CFAKE_FIND_BASIC=ON (cache variable or environment) it first checks
pkg-config and a direct -l<name> compiler link probe derived from the
package name, and falls back to the package files if both fail. The
fast path probes headers/libraries with the configured compiler so
the toolchain include and lib paths are honoured, and creates the
usual imported targets/compile usage. PKG_CONFIG overrides the
pkg-config executable for all probes and pkg_check_modules calls.

Platform identity (target vs host), never uname:
  CMAKE_SYSTEM_NAME / CMAKE_SYSTEM_PROCESSOR / CMAKE_SYSTEM_VERSION /
  CMAKE_SYSTEM describe the TARGET and are derived at configure time from
  the target compiler's own predefined macros ($CC $CPPFLAGS $CFLAGS -dM -E),
  refined by $CC -dumpmachine. CMAKE_HOST_SYSTEM_* describe the HOST and
  are derived the same way from HOSTCC (with no target flags). Upstream
  cmake keeps the same split: CMAKE_SYSTEM_* is "the OS we build for"
  (defaults to the host values only when nothing sets it), while
  CMAKE_HOST_SYSTEM_* is "the OS cmake itself runs on" -- and upstream
  only sets the target from the host via uname when no toolchain or
  -DCMAKE_SYSTEM_NAME override exists. Here the target always comes from
  the compiler, so cross builds and "gcc -m32" style flag tricks answer
  correctly. -DCMAKE_SYSTEM_NAME=... and -DCMAKE_SYSTEM_PROCESSOR=...
  on the command line override the probe and mark CMAKE_CROSSCOMPILING
  TRUE, as a toolchain file would upstream. CMAKE_SYSTEM_VERSION is
  empty unless passed explicitly (the kernel release of the build host
  is a host fact, exposed only as CMAKE_HOST_SYSTEM_VERSION would be by
  upstream, which we leave empty rather than calling uname -r).
  UNIX/APPLE/WIN32/CYGWIN/MSYS/MINGW/MSVC follow the derived target name.
  The raw relevant macro lines and both triplets land in config.mak as
  comments / CMAKE_SYSTEM_TRIPLET / CMAKE_HOST_SYSTEM_TRIPLET.

HOST_TOOLS (Q4): set_target_properties(gen PROPERTIES HOST_TOOLS ON)
compiles and links that target with HOSTCC/HOSTCXX and plain ar/ranlib.
Native builds: no-op. Cross builds: other targets keep CC/CROSS_COMPILE.
No second configure run is needed.

Finding libraries and install(EXPORT) (Q6): nothing about where a library
lives is hardcoded. With a properly configured compiler, "-lssl" links
libssl wherever it is (the -L path comes from LDFLAGS), and pkg-config
describes the same thing. Order is always: $PKG_CONFIG first (env
PKG_CONFIG wins, then <triplet>-pkg-config, then pkg-config; honouring
PKG_CONFIG_LIBDIR/PKG_CONFIG_SYSROOT_DIR), then a direct -l<name> link
probe with the compiler as configured. install(EXPORT <set> DESTINATION
<dir>) therefore writes a description only, one line per target:
  # cfake-target: name=X type=SHARED pkgconfig=demofoo libs=-lm
No absolute library path and no install prefix is baked into that file,
so cross builds and DESTDIR stay correct. Consumer side find_package
reads the description, asks $PKG_CONFIG for the module, and falls back
to plain -l<name> plus the consumer's own CPPFLAGS/LDFLAGS. The format
can grow a field whenever a real consumer needs one (see
tests/demo-export/run.sh).

cfake specific extensions
------------------------------
These are the repl-only knobs. Upstream cmake has no equivalent; recipes
that use them need cfake (or a one-line patch where noted).

HOST_TOOLS / HOST_COMPILER (target property, Q4):
  set_target_properties(gen PROPERTIES HOST_TOOLS ON)
  Builds only that target with HOSTCC/HOSTCXX and plain ar/ranlib.
  HOST_COMPILER ON is accepted as a spelling alias. No second configure.

INTERFACE_PKGCONFIG_MODULE (imported-target property):
  set_target_properties(x PROPERTIES INTERFACE_PKGCONFIG_MODULE demofoo)
  Tells the link closure to add $PKG_CONFIG --libs demofoo tokens.
  Our EXPORT files set this from the pkgconfig= field of the description.

CFAKE_PKGCONFIG_MODULE (target property, internal):
  Same effect as INTERFACE_PKGCONFIG_MODULE for targets created by our
  find_package fallback. Projects should use INTERFACE_PKGCONFIG_MODULE.

Compiler identity override (for bespoke compilers such as cproc, 8cc):
  cfake identifies the compiler by predefined macros, like upstream.
  An unknown compiler reports Unknown. It never guesses GNU.
  To declare a compatibility surface, pass both variables:
    -DCMAKE_C_COMPILER_ID=CPROC -DCMAKE_C_COMPILER_SIMULATE_ID=GNU
    -DCMAKE_CXX_COMPILER_ID=CPROC -DCMAKE_CXX_COMPILER_SIMULATE_ID=GNU
  Scripts that branch on the ID then see CPROC, while GNU-surface
  checks (CMAKE_COMPILER_IS_GNUCC and friends) still pass through
  the SIMULATE_ID. Versions come from the compiler itself.

CFAKE_FIND_BASIC (cache variable or environment, default OFF):
  Prefer cheap package discovery before evaluating package-specific
  Find<name>.cmake or <name>Config.cmake files. Probes pkg-config
  (honouring PKG_CONFIG/PKG_CONFIG_LIBDIR/PKG_CONFIG_SYSROOT_DIR) and
  a direct -l<name> compiler link probe, then falls back to package
  files when they fail. With OFF the package files run first and the
  probes remain the last resort. Compiler probes use CC/CPPFLAGS/
  CFLAGS/LDFLAGS, so cross-toolchain paths stay authoritative.

CFAKE_ALLOW_NETWORK (cache variable or environment, default OFF):
  -DCFAKE_ALLOW_NETWORK=ON permits network downloads. The knob
  gates file(DOWNLOAD ...) at configure time, ExternalProject_Add, and
  the build-time helper scripts for llama.cpp UI assets and test models.
  In all cases the download tool is curl. file(DOWNLOAD) honours STATUS
  and EXPECTED_HASH. Without STATUS a failed download is a fatal error.
  At build time the generated Makefile exports the knob from config.mak,
  so a -P script sees the configure-time choice. Default OFF keeps the
  no-network-during-build policy of blog 5.

CFAKE_VERBOSE=1 (environment):
  Echoes every probe compile/link and pkg-config invocation on stderr.
  The generated Makefile printf debugging equivalent is "make V=1".

CFAKE_SHARE=<dir> (environment):
  Directory holding modules/*.cmake. Defaults to
  <exe-dir>/../share/cfake. eval.lua is embedded, so no share
  lookup is needed for it.

CFAKE_DEBUG_PARSE / CFAKE_DEBUG_INSTALL (environment, debug):
  Dump parsed command nodes / install records on stderr. For developing
  cfake itself; not part of the stable interface.

The EXPORT description format (Q6), one line per installed target:
  # cfake-target: name=X type=SHARED pkgconfig=<module> libs=<...>
  # cfake-target: name=X type=STATIC fallback=-l<name> libs=<...>
Fields: name, type, pkgconfig (module for $PKG_CONFIG), libs (plain
link tokens, ;-joined), inc (interface include dirs, ;-joined; build and
source tree paths are never written), fallback (-l<name> when there is
no pkg-config module). Consumers: find_package(<name>) in cfake
searches <prefix>/lib/cmake/<name>/ (and CMAKE_PREFIX_PATH equivalents)
for *Targets.cmake and understands these lines.

Divergences from upstream cmake:
- No network: FetchContent, ExternalProject_Add, file(DOWNLOAD) fail loudly.
- check_*_source_runs and try_run use compile-only probes (cross-safe).
- file(GLOB) results freeze at configure time; re-run cfake after
  adding sources. No build-time reconfigure callback exists.
- Per-config flags (CMAKE_C_FLAGS_DEBUG etc.) are empty by design.
- GNUInstallDirs here always uses lib, never lib64, and probes nothing.

Chroot test example (sabotage-native):
  CONFIG=/root/sabotage-root/config ./enter-chroot /bin/sh -c \
    'cd /tmp && mkdir -p b && cd b && /src/cfake/cfake ...'
Generated build: make -C <build> [-jN] [V=1]; make install DESTDIR=<stage>.
