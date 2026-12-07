cmake-repl
==========

Drop-in cmake replacement. C + Lua (vendored Lua 5.2.4 for development;
the release build links system Lua, see Makefile USE_SYSTEM_LUA=1).
It evaluates CMakeLists.txt scripts and generates config.mak plus a
standalone GNU Makefile. The generated Makefile never calls cmake-repl.

Build (plain GNU make, no network, no generated files):
  make -C cmake-repl
  make -C cmake-repl install PREFIX=/usr/local DESTDIR=/tmp/stage
System-Lua build:
  make -C cmake-repl USE_SYSTEM_LUA=1 LUA_CFLAGS=... LUA_LIBS=...

Use (recipe compatible; every -DCMAKE_WHATEVER is parsed):
  cmake-repl [options] [source-dir]
  cmake-repl -S <src> -B <build> -DNAME=value ...
  cmake-repl --prefix=<dir> ...   (alias for -DCMAKE_INSTALL_PREFIX)
Options -Wno-dev, -G <gen>, --trace etc. are accepted and ignored.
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
find_package uses our Find modules, then pkg-config, then -l<name> probes.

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
  # cmake-repl-target: name=X type=SHARED pkgconfig=demofoo libs=-lm
No absolute library path and no install prefix is baked into that file,
so cross builds and DESTDIR stay correct. Consumer side find_package
reads the description, asks $PKG_CONFIG for the module, and falls back
to plain -l<name> plus the consumer's own CPPFLAGS/LDFLAGS. The format
can grow a field whenever a real consumer needs one (see
tests/demo-export/run.sh).

cmake-repl specific extensions
------------------------------
These are the repl-only knobs. Upstream cmake has no equivalent; recipes
that use them need cmake-repl (or a one-line patch where noted).

HOST_TOOLS / HOST_COMPILER (target property, Q4):
  set_target_properties(gen PROPERTIES HOST_TOOLS ON)
  Builds only that target with HOSTCC/HOSTCXX and plain ar/ranlib.
  HOST_COMPILER ON is accepted as a spelling alias. No second configure.

INTERFACE_PKGCONFIG_MODULE (imported-target property):
  set_target_properties(x PROPERTIES INTERFACE_PKGCONFIG_MODULE demofoo)
  Tells the link closure to add $PKG_CONFIG --libs demofoo tokens.
  Our EXPORT files set this from the pkgconfig= field of the description.

CMAKE_REPL_PKGCONFIG_MODULE (target property, internal):
  Same effect as INTERFACE_PKGCONFIG_MODULE for targets created by our
  find_package fallback. Projects should use INTERFACE_PKGCONFIG_MODULE.

CMAKE_REPL_VERBOSE=1 (environment):
  Echoes every probe compile/link and pkg-config invocation on stderr.
  The generated Makefile printf debugging equivalent is "make V=1".

CMAKE_REPL_SHARE=<dir> (environment):
  Directory holding eval.lua and modules/*.cmake. Defaults to
  <exe-dir>/../share/cmake-repl, or <exe-dir> itself in a dev tree
  (when <exe-dir>/modules/GNUInstallDirs.cmake exists).

CMAKE_REPL_DEBUG_PARSE / CMAKE_REPL_DEBUG_INSTALL (environment, debug):
  Dump parsed command nodes / install records on stderr. For developing
  cmake-repl itself; not part of the stable interface.

The EXPORT description format (Q6), one line per installed target:
  # cmake-repl-target: name=X type=SHARED pkgconfig=<module> libs=<...>
  # cmake-repl-target: name=X type=STATIC fallback=-l<name> libs=<...>
Fields: name, type, pkgconfig (module for $PKG_CONFIG), libs (plain
link tokens, ;-joined), inc (interface include dirs, ;-joined; build and
source tree paths are never written), fallback (-l<name> when there is
no pkg-config module). Consumers: find_package(<name>) in cmake-repl
searches <prefix>/lib/cmake/<name>/ (and CMAKE_PREFIX_PATH equivalents)
for *Targets.cmake and understands these lines.

Divergences from upstream cmake:
- No network: FetchContent, ExternalProject_Add, file(DOWNLOAD) fail loudly.
- check_*_source_runs and try_run use compile-only probes (cross-safe).
- file(GLOB) results freeze at configure time; re-run cmake-repl after
  adding sources. No build-time reconfigure callback exists.
- Per-config flags (CMAKE_C_FLAGS_DEBUG etc.) are empty by design.
- GNUInstallDirs here always uses lib, never lib64, and probes nothing.

Chroot test example (sabotage-native):
  CONFIG=/root/sabotage-root/config ./enter-chroot /bin/sh -c \
    'cd /tmp && mkdir -p b && cd b && /src/cmake-repl/cmake-repl ...'
Generated build: make -C <build> [-jN] [V=1]; make install DESTDIR=<stage>.
