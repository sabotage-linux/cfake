cmake-repl initial investigation report
=======================================

Date: investigation in this tree (sabotage rootfs, 1382 packages in src/pkg).
Goal restated: a drop-in cmake replacement that evaluates CMake scripts and
generates config.mak (switches) plus a Makefile that includes it. The generated
Makefile must not call back into the cmake-repl executable. cmake-repl itself
must build from a plain GNU Makefile. Language: C, optionally with Lua embedded
if Lua gives a real advantage. Recipes in src/pkg are read-only for this work
(another agent modernizes them). Testing via enter-chroot with CONFIG set.

Please read section 6 (decisions needed) before I write code. Nothing below
assumes an answer to those questions without marking the assumption.

1. Scope in this tree (counts)
------------------------------
- 61 of 1382 recipes mention cmake.
- 55 actually invoke a cmake binary in [build] (command position, not only a
  [deps.host] line). Verified by hand for the ambiguous ones.
- 6 mention cmake only as a host dependency and never invoke it:
  libyajl (own ./configure), llvm-clang34 + llvm-clang36 (own ./configure),
  mono (autogen.sh), zig (./build script), neovim (delegates to the upstream
  Makefile, which calls cmake itself; recipe never does). These 6 need no
  replacement work unless the other agent changes the recipes, and neovim
  would need its upstream Makefile considered separately.
- So the real target set today is 55 recipes, minus cmake itself (1), i.e. 54
  downstream packages. That breaks down by difficulty (see section 4):
  a small core set is very tractable, a long tail is large (Qt6, LLVM 6,
  Dolphin, WebKitGTK2, obs-studio, drawpile, inkscape, mysql, ppsspp...).

Invocation shapes seen in the 55 (all must work unchanged, recipes frozen):
- Out-of-source: `mkdir build && cd build; cmake [flags] ..` (majority).
- In-source: `cmake [flags] .` (yaml-cpp, vulkan-headers, awesome variant).
- Source in a subdirectory: librexgen passes `../src`.
- Flags: mostly -DCMAKE_INSTALL_PREFIX="$butch_prefix" (empty prefix is
  normal in sabotage! butch_prefix="" after normalization, i.e. the
  sabotage `--prefix=` empty case from blog/5), -DCMAKE_VERBOSE_MAKEFILE=ON,
  -DCMAKE_NOT_USING_CONFIG_FLAGS=ON (19 recipes; see gotcha G6), plus
  per-package -D<OPTION>=<val> (e.g. -DENABLE_CJSON_UTILS=ON, -DWANT_TESTS=OFF,
  -DLIBUV_BUILD_TESTS=OFF, -DBUILD_SHARED_LIBS, BUILD_TESTING...).
- Cross flags (41 recipes): -DCMAKE_FIND_ROOT_PATH=$butch_root_dir$butch_prefix
  (note: path built by string concat, empty prefix collapses to rootfs root),
  -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER, _MODE_INCLUDE=ONLY,
  _MODE_LIBRARY=ONLY, and -DCMAKE_AR/LD/NM/OBJCOPY/OBJDUMP/STRIP=
  "$CROSS_COMPILE"<tool>. Recipes also pre-create wrapper scripts named
  ${CROSS_COMPILE}ar etc. in the build dir. Under blog/5 rules all of this is
  redundant: CC/CXX (possibly multi-word, e.g. config.cross sets
  CC="$triplet-gcc -L$R/lib -isystem $R/include"), CPPFLAGS, CFLAGS, CXXFLAGS,
  LDFLAGS, HOSTCC/HOSTCXX and CROSS_COMPILE=$triplet- already encode the
  toolchain. The replacement should accept these -D flags and ignore/map
  them (record AR/LD/NM/... into config.mak when given), never require a
  toolchain file, and never search the host filesystem for headers/libraries.
- Environment is the contract: CC, CXX, HOSTCC, HOSTCXX, CPPFLAGS, CFLAGS,
  CXXFLAGS, LDFLAGS, optcflags/optldflags are folded into CFLAGS/LDFLAGS by
  the recipes (e.g. CFLAGS="-D_GNU_SOURCE $optcflags"). Per blog/5, required
  flags come first, user flags last so the user can override. There is no
  Debug/Release dimension: CMAKE_BUILD_TYPE (13 recipes pass Release/release/
  RelWithDebInfo/RELEASE...) and CMAKE_C_FLAGS_<CONFIG> must be accepted and
  then ignored for flag purposes; "release" is whatever CFLAGS says
  (-O3 -flto). Two recipes (hiawatha, wslay) hard-set CMAKE_BUILD_TYPE inside
  CMakeLists.txt; that must not inject -O/-g either.
- Post-configure contract of every recipe: `make -j$MAKE_THREADS [VERBOSE=1]`
  then `make DESTDIR="$butch_install_dir" install`. So the generated Makefile
  needs: default target = all artifacts, install honoring DESTDIR+prefix,
  V=1 verbose convention, and parallel-safe rules (-j). No re-entry into
  cmake-repl at build time (unlike real cmake, whose Makefile re-runs cmake
  via cmake_check_build_system).

2. Language decision: C core, Lua as the script-language engine (recommendation)
---------------------------------------------------------------------------------
You said: written in C, but may use Lua if it gives a real advantage.
Recommendation: YES, embed Lua. It is the only option that is both honest to
"C" and tractable. Reasoning, with sabotage facts:

- Lua is already in the tree and already installed in the chroot:
  lua52 (Lua 5.2.4) and lua53 (Lua 5.3.6) recipes exist, sources are extracted
  under src/build/lua5{2,3}/, binaries are /bin/lua5.2 and /bin/lua5.3, headers
  under /opt/lua5.{2,3}/include/lua5.{2,3}/ (symlinked from /usr/include),
  static liblua.a under /lib/lua5.{2,3}/, pkg-config files lua-5.{2,3}.pc.
- Lua is NOT in stage0/base: stage0 = base-sys (busybox+services) + stage0-gcc
  + stage0-musl + base-dev (jobflow, sabotage-core, kernel-headers, patch,
  binutils, make). No lua, no python there. python and python3 are ordinary
  late packages (python3 deps: libc, curses, libressl, bzip2, expat, libffi,
  readline, gettext, zlib, sqlite). Consequence: cmake-repl CANNOT depend on
  a system lua or python that is not yet built. It must vendor the Lua sources
  (amalgamated or the src/*.c set from lua-5.2.4/5.3.6 already in
  src/tarballs) into cmake-repl/ and compile them in with its own plain
  Makefile. That is ~20k lines of C that compiles standalone in seconds with
  `cc -O2` and no generated headers. Vendoring also solves the bootstrap
  question completely: cmake-repl needs only a host C compiler + GNU make,
  exactly like blog/5 asks ("as little external dependencies as possible").
- Why Lua helps specifically here (not generic praise):
  * CMakeLists.txt semantics are dynamic and stringly: variables are lists
    (semicolon-joined strings), truthiness is a string predicate, scopes are
    directory-scoped with parent inheritance, functions/macros have
    argument-list and ARGN semantics, and conditionals evaluate arbitrary
    expressions. In Lua each cmake variable maps to one string slot in a
    scope-chain table; `set/list/string/if/foreach/while/function/macro`
    become small Lua-exposed C functions over that table. In pure C the same
    evaluator means hand-rolled dynamic arrays, hash tables, closures for
    functions/macros, and an expression parser for if() — doable, but it is
    where the bugs live and it would roughly double the evaluator size.
  * The hard tail of CMake (generator expressions $<...>, target properties,
    install(EXPORT ...), find_package config mode) is already string template
    expansion plus table lookup. Lua patterns/string.gsub make that a
    100-line job; in C it is a small recursive-descent expander that must be
    debugged blind.
  * Upstream Find modules and GNUInstallDirs.cmake are themselves CMake
    scripts. If the evaluator is good, they run as data. With Lua we can
    also ship our own corrected module library (see G4) as .lua/.cmake files
    loaded at configure time, without recompiling the binary per fix.
- Costs/risks of Lua, stated plainly:
  * Version fork: 5.2 vs 5.3 differ in integer division, bitwise operators
    (5.3 only), utf8, table.pack/unpack names. Pick ONE and vendor it.
    Recommendation: 5.2.4 (smaller, matches the extracted tree, no integer
    subtleties; strings stay strings). Do not support both.
  * Lua must be sandboxed: no io/os exposure to CMake scripts beyond what
    cmake-repl explicitly registers (file(), execute_process run in a
    controlled way). Upstream scripts call execute_process(COMMAND ...)
    rarely in our core set (mbedtls uses it for python config.py queries);
    see G5.
  * Binary size/build time: vendored Lua adds ~1-2 s compile and ~200 KB.
    Negligible next to cmake's current 11 MB binary / 63 MB install tree.
- Pure-C alternative (for comparison): single C program, no Lua. Parser +
  evaluator + probes + Makefile emitter in C99 only. Feasible for the core
  set (section 4, tier 1) but the genex/target-property machinery and the
  if() expression language become the long pole. Estimate delta in section 5.
  My advice: C + vendored Lua 5.2. If you want zero Lua, say so and I will
  scope tier 1 only in pure C and defer genex-heavy packages (libuv, mbedtls
  tests) explicitly.

Architecture in one paragraph: one C binary `cmake-repl`. main.c: CLI
compat (-DNAME=V[:TYPE], -S/-B, source dir positional, --install-prefix style
aliases, -Wno-dev, -DCMAKE_VERBOSE_MAKEFILE etc. accepted), reads env
(CC/CXX/HOSTCC/HOSTCXX/CPPFLAGS/CFLAGS/CXXFLAGS/LDFLAGS/CROSS_COMPILE/
PKG_CONFIG*), writes nothing to the build tree except probe temp files.
Evaluator: C hosts a Lua state; Lua code (embedded as a string and/or shipped
modules) implements the CMake language on top of C primitives (probe_compile,
probe_link, pkg_config, read_file, glob, make_directory...). Output phase
(explained in section 3) is plain C iterating the target/install tables.
Build of cmake-repl itself: top-level GNU Makefile, `make` -> ./cmake-repl,
`make install DESTDIR=... PREFIX=...` -> bin/cmake-repl + share/cmake-repl/
modules. No generated files, no libtool, no network.

3. What the replacement emits (and the blog/5 mapping)
-----------------------------------------------------
For a configure run in build dir B with source dir S:
- B/config.mak : every switch, in make syntax, so `make` later needs no env:
    prefix (default: empty? see Q2; sabotage passes -DCMAKE_INSTALL_PREFIX=""
      via $butch_prefix, so empty must round-trip as empty, not collapse to
      /usr/local), bindir/sbindir/libdir/libexecdir/includedir/mandir/
      sysconfdir/docdir/... derived GNUInstallDirs-style (lib, never lib64;
      sabotage already patches real cmake to force lib — see KEEP/cmake-
      lib64.patch — and disables lib32/lib64 find paths), DESTDIR-independent.
    CC CXX HOSTCC HOSTCXX AR RANLIB STRIP ... (AR etc. from -DCMAKE_AR or
      ${CROSS_COMPILE}ar; HOSTCC from env, default = CC only when not cross),
    CPPFLAGS CFLAGS CXXFLAGS LDFLAGS exactly as exported by the user (required
      flags are NOT baked in here; the Makefile composes required+user at
      use site per blog/5 ordering), PKG_CONFIG/PKG_CONFIG_LIBDIR/
      PKG_CONFIG_SYSROOT_DIR pass-through, CROSS_COMPILE.
    Every -D option and every option() with its effective ON/OFF value, plus
    probe results (HAVE_*), as make variables for debugging/re-runs.
    V flag handling stays in the Makefile (V=1), not here.
- B/config.h (only if the project calls configure_file): generated by the
  evaluator with @VAR@/${VAR} substitution and #cmakedefine handling. No
  hardcoded -isystem anywhere: include dirs from the project become plain
  -I flags in the Makefile; CPPFLAGS already carries any user -isystem.
- B/Makefile : standalone GNU make, includes config.mak, never mentions
  cmake-repl. Contents:
    * one compile rule per (target, source) with correct per-target flags:
      target_compile_definitions/options/includes, add_definitions/
      add_compile_options directory scope, source PROPERTIES, and the
      $<BUILD_INTERFACE:...>/install-interface genexes resolved at configure
      time (install-interface drops out of the build rules entirely).
    * link rules: add_library STATIC -> $(AR) rcs + $(RANLIB); SHARED ->
      CC/CXX -shared with -Wl,-soname,libX.so.<SOVERSION from VERSION/SOVERSION
      properties>, and the usual libX.so -> libX.so.<soversion> symlinks
      created at install time (or build time — Q5); MODULE -> -shared;
      OBJECT, INTERFACE (header-only: no rule, flags propagate), ALIAS
      (name resolution only, e.g. libuv's libuv::libuv), IMPORTED (prebuilt:
      link line + flags only, no rule).
    * target_link_libraries transitive closure flattened at configure time
      (plain names, -lfoo, file paths, other targets, :: namespaced targets,
      ${} var lists). Cyclic static-lib groups: emit as repeated list once;
      note as gotcha G7 if a package needs --start-group.
    * custom commands/targets: add_custom_command(TARGET/OUTPUT ...),
      add_custom_target(... ALL/DEPENDS/BYTPRODUCTS), file(GENERATE ...),
      file(WRITE...) at configure time. These become explicit make rules;
      commands are the literal shell commands from the script (no cmake -E
      re-entry; implement the common cmake -E equivalents as /bin/sh snippets
      in the rule, e.g. copy_if_different -> cmp -s || { cp; }).
    * install rules: install(TARGETS/FILES/DIRECTORY/PROGRAMS/EXPORT/CODE/
      SCRIPT) -> lines using `install -D -m <mode> ... $(DESTDIR)$(prefix)/...`
      with explicit modes (blog/5: never inherit umask). install(CODE ...)
      becomes a shell snippet; the two CODE shapes in tree (copy_if_not_exists
      helper, hiawatha) map to `test -e ... || install -D -m 644 ...`.
      install(EXPORT) is the hard one: real cmake writes
      <prefix>/lib/cmake/<pkg>/<pkg>Targets.cmake describing imported targets
      for downstream find_package(config) consumers. Decision needed (Q6):
      emit a minimal Targets file (INTERFACE include dirs + link libs as plain
      paths/-l) since nothing in the 55 consumes another's export at build
      time today (they are built standalone); full fidelity deferred.
    * add_test/enable_testing: emit a `test`/`check` target only if the
      project defines one or testing is enabled; the recipe contract never
      runs tests, so this is best-effort (Q7).
  Parallel safety: every generated header (configure_file outputs, custom
  command outputs) is a prerequisite of consumers via explicit dependencies
  collected during evaluation; object rules depend on the target's generated
  headers. This is the classic broken-parallel-build trap blog/5 warns about;
  the evaluator records file-level deps as it goes.
  Cross/host tools: a target compiled with HOSTCC (host-compile a generator)
  or linked for host execution gets .host.o-style outputs. Real cmake does
  this via ExternalProject/host builds (llvm-clang601 recipe does a whole
  second cmake run in HOST/); cmake-repl should support per-target
  HOSTCC compile as a property (Q4) instead of a second configure. In the
  55, cross recipes never set HOSTCC explicitly except config.cross
  (HOSTCC=gcc); per-target host tools appear in tier-3 packages mostly.
- B/CMakeCache.txt : write a near-empty stub recording the -D options, purely
  so humans/scripts grepping the cache do not break. Not read back. (Real
  cmake's cache is a second config system; blog/5 says config.mak is the
  config. One source of truth, in config.mak.)
- No other files. In particular: no cmake_install.cmake re-run, no
  Makefile.cmake/check_build_system rule, no .o files from configure probes
  left behind (probes use a temp dir under B/CMakeFiles/probes or mkdtemp).

Re-configure: running cmake-repl again in B overwrites config.mak+Makefile
from scratch (fresh evaluation). Editing CMakeLists.txt does NOT auto-trigger
anything at make time (no callback) — user re-runs cmake-repl. This matches
blog/5's config.mak philosophy and keeps the Makefile standalone. Cache of
probe results: stored as comments/variables in config.mak is fragile for
re-runs with changed env; simpler: re-probe every run (probes are small
compiles, ~10-50 ms each; even 200 probes = seconds). Decision Q3.

4. Feasibility by tier (the 54 downstream + cmake itself)
---------------------------------------------------------
Method: read every invoking recipe; for 17 packages the sources are already
extracted under src/build/<pkg>/ (libcjson, libuv, hiawatha, freeglut,
libwslay (build/libwslay), libtins, mbedtls 2.16, vulkan-headers,
extra-cmake-modules, ...). Others exist only as tarballs in src/tarballs or
not yet downloaded (cmark, cmocka, jsoncpp, capstone, graphite2, libzip,
yaml-cpp, libgit2, libx265, mimalloc...). Tarball presence checked; missing
ones download via the normal butch mirror flow inside the chroot (no network
in cmake-repl itself, ever).

Tier 1 — core evaluator suffices (target: first milestone):
  libcjson (cJSON 1.7.19, extracted, already built once with real cmake:
  build/ contains libcjson.so, libcjson.pc — good oracle), libwslay (tiny,
  38-line top level), vulkan-headers (header-only install), libuv 1.51.0
  (extracted + previously built: libuv.so/.a/.pc present; 816-line
  CMakeLists, uses $<...> genexes 34x but of the simple $<BOOL:...>/
  $<CONFIG:...> shapes, find_package(Threads) only as comment+manual),
  hiawatha 10.5 (extracted; old-style: include(Check*) x5, vendored
  cmake/GNUInstallDirs.cmake copy in-tree, install(CODE copy_if_not_exists)),
  freeglut 3.0.0 (extracted; pkg_check_modules + check_type_size),
  libtins 3.2 (extracted; find_package only), mbedtls 3.6.x (extracted 2.16.4
  and 3.6.4 in tree; find_package(Python3)/Threads, execute_process for
  config.py queries, generated headers via custom commands in subdirs),
  extra-cmake-modules 5.29.0 (extracted; itself a CMake-script package:
  installs modules + a config file; mostly install(FILES/DIRECTORY) +
  configure_package_config_file — good stress test for module loading).
  Realistically tier 1 = {libcjson, libwslay, vulkan-headers, libuv,
  hiawatha, freeglut, libtins, mbedtls, extra-cmake-modules} = 9 packages.
  Command surface needed (surveyed across all extracted trees: 556 distinct
  command names appear tree-wide incl. upstream test-only helpers; the
  9 tier-1 packages use ~35): set/unset, if/else/elseif/endif, foreach,
  while, function/endfunction, macro/endmacro, return, break/continue,
  list (APPEND/GET/LENGTH/FIND/JOIN/REMOVE_AT/INSERT/SORT/...), string
  (CONCAT/REPLACE/REGEX/TOLOWER/TOUPPER/LENGTH/SUBSTRING/...), math(EXPR),
  message (all modes incl. FATAL_ERROR), option, cmake_dependent_option,
  cmake_minimum_required, cmake_policy (accept+ignore), project(...VERSION/
  LANGUAGES/DESCRIPTION), enable_language, include, find_package /
  find_library / find_path / find_program / find_file (with blog/5 semantics,
  see below), add_subdirectory, add_library/add_executable (all types +
  ALIAS/IMPORTED/INTERFACE), target_* (link_libraries, include_directories,
  compile_definitions, compile_options, link_options, sources,
  link_directories), add_/include_directories, add_definitions,
  add_compile_options/add_link_options, add_dependencies, set_target_
  properties / set_property / get_property / get_target_property,
  set_source_files_properties, add_custom_command/add_custom_target,
  configure_file, file (GLOB/GLOB_RECURSE/WRITE/READ/MAKE_DIRECTORY/COPY/
  GENERATE/RELATIVE_PATH/TO_NATIVE_PATH...), get_filename_component,
  cmake_path (subset), install (all forms above), add_test/enable_testing
  (emit-only), mark_as_advanced (accept), execute_process (restricted, G5),
  try_compile (accept via probe, G5), Check* modules (see G4): 
  check_include_file(s), check_function_exists, check_symbol_exists,
  check_library_exists, check_c_compiler_flag/check_cxx_compiler_flag,
  check_c_source_compiles, check_type_size, check_struct_has_member,
  test_big_endian, plus CMakePackageConfigHelpers pieces
  (configure_package_config_file, write_basic_package_version_file) as
  template emitters, and GNUInstallDirs as OUR module (G4).
  find_package semantics per blog/5 (this is a design commitment, flag if
  wrong): Module mode first via our own Find<Name>.cmake from
  CMAKE_MODULE_PATH then share/cmake-repl/modules/; our Find modules do NOT
  search absolute paths or the filesystem: they probe-compile/link with
  $CC $CPPFLAGS $CFLAGS ... -lfoo $LDFLAGS and try pkg-config
  ($PKG_CONFIG or <triplet>-pkg-config or pkg-config, honoring
  PKG_CONFIG_LIBDIR/PKG_CONFIG_SYSROOT_DIR) — exactly blog/5's "try -lfoo,
  fall back to pkg-config". Config mode (<Name>Config.cmake in the tree or
  under ${prefix}/lib/cmake/<name>/): evaluate it (it will find our emitted
  minimal Targets file). REQUIRED failure = FATAL_ERROR like real cmake;
  version requests: approximate with a warning unless the module sets
  <Name>_VERSION. find_library/find_path: probe via compiler (compile a
  test including the header / linking -l<name>); -D<name>_LIBRARY=,
  -D<name>_INCLUDE_DIR= etc. (cache-var overrides from the command line)
  win over probing. No PATHS/HINTS filesystem scanning, ever; PATHS args are
  accepted and turned into -I/-L candidates only if the script passes them
  explicitly (that is the script author naming a location, not us scanning).

Tier 2 — same evaluator, more modules/probes (weeks 3-6):
  cmark, cmocka, jsoncpp (recipe -DJSONCPP_WITH_TESTS=OFF, -DCCACHE_FOUND=OFF
  must be accepted as plain vars), capstone, graphite2, libzip (finds zlib/
  bzip2/lzma/openssl via pkg-config mostly), yaml-cpp (old, in-source build;
  expects boost include path via -I from CPPFLAGS), libgit2 (finds zlib,
  libssh2, openssl, pcre... via our Find stubs/pkg-config; large source list
  via GLOB — file(GLOB) must work), libyajl is skip (no cmake), mimalloc,
  libx265 (ASM sources .asm — assembler rule via CC -c with .S handling;
  cmake-repl must map .asm/.S/.s to a compile-with-CC -c rule and not choke),
  h2o (has embedded mbedtls + mruby options; recipe disables both),
  cppzmq/zeromq (find_package(Threads), pkg-config), libptytty, sdl2-sound,
  wabt (needs python? no—C++ core + wasm2c), awesome (Lua C module? awesome
  is Lua+xcb; find_package(Lua) via pkg-config lua5.2 — relevant!),
  aqemu (Qt4 — probably dead, needs Qt4; treat as wontfix unless other agent
  says otherwise), drawpile (Qt5 — find_package(Qt5...) config mode heavy;
  defer), karchive (ECM-based; needs ECM modules from extra-cmake-modules
  tier-1 output — plausible once tier 1 lands), librexgen (flex/bison custom
  commands; generated .cc from .l/.y via add_custom_command — must work),
  znc (1.9.1 extracted; modules: perl/python/tcl optional OFF in recipe;
  find_package for OpenSSL/zlib/ICU via pkg-config), intel-gmmlib (plain C++;
  fine), tesseract (leptonica via pkg-config), innoextract, unsf,
  vvvvvv, tome2, openxcom, dolphin (Huge: SDL2, ALSA, udev, EGL... find_many;
  defer to tier 3), ppsspp, milkytracker, softethervpn (extracted; mostly C
  with own sub-makefiles glue), mysql (very large; defer), igmm intel-media-
  driver (needs libva etc.; defer), obs-studio (extracted 29.x in tree;
  Qt+ffmpeg plugin graph; defer), webkitgtk2 (mega; wontfix for now),
  qt6 (mega; its recipe even sets FETCHCONTENT_FULLY_DISCONNECTED=ON to stop
  downloads — FetchContent must be stubbed to FATAL_ERROR with a clear
  message, never network. Qt6 itself is tier-4/wontfix initially),
  llvm-clang601 (has a HOST build phase; per-target HOSTCC in section 3 is
  the intended path; still huge — defer), cmake itself (replace-or-not is
  Q8; bootstrapping cmake with cmake-repl is the ultimate dogfood test but
  cmake's own build uses generated headers + tools (kwsys) — feasible late,
  not needed for milestone 1).

Tier 3/4 — expected blockers beyond evaluator completeness: packages needing
real find_package(Config) ecosystems (Qt5/Qt6, KDE Frameworks), generated
code from host tools built mid-build (moc/uic/rcc equivalents via custom
commands — supported in principle once add_custom_command is solid),
ExternalProject_Add (must FATAL_ERROR cleanly; check tree usage: none in
tier 1/2 top-levels surveyed), FetchContent (same), try_run / check_*_runs
(G5), ASM_NASM/custom languages (reject).

5. Estimates (single developer, this tree, chroot testing)
-----------------------------------------------------------
Assumes C + vendored Lua 5.2 (recommended path). Pure-C adds ~40% to the
evaluator line items and removes the genex shortcut.

- Skeleton: plain Makefile (cc only), vendored Lua build, CLI compat,
  config.mak writer, probe harness (compile/link probes in temp dir),
  message/option/set/list/string/math core.               3-5 days.
- Evaluator completeness for tier 1 (control flow, functions/macros,
  file/get_filename_component, configure_file, include + module path,
  directory scoping, PROJECT_*/CMAKE_CURRENT_* vars, GNUInstallDirs ours):
                                                             1-2 weeks.
- Targets + Makefile emitter (rule gen, flags composition per blog/5
  ordering, custom commands/targets, install incl. CODE/DIRECTORY,
  SONAME symlinks, shared/static/module/object/interface/alias/imported,
  genex subset: $<BOOL>, $<CONFIG>->empty, $<BUILD_INTERFACE>,
  $<INSTALL_INTERFACE>(dropped), $<TARGET_FILE>, $<COMPILE_LANGUAGE>,
  $<C_COMPILER_ID>/<CXX_COMPILER_ID> minimal, $<IF:...> simple):
                                                             1-2 weeks.
- Probes + Find stubs wired to pkg-config and -l probing; Check* modules
  reimplemented over probes (not upstream copies — see G4); Threads/PkgConfig/
  PythonInterp/(Python3 Interpreter) stubs; test_big_endian via compile-time
  constant trick (never run):                               3-5 days.
- Tier-1 bring-up + fix cycles in chroot (libcjson, libwslay, vulkan,
  libuv, hiawatha, freeglut, libtins, mbedtls, ECM):        1-2 weeks.
Subtotal to tier-1 done (9 packages build+install under butch env):
  ~4-6 weeks elapsed. Binary size ~400-600 KB, builds in <5 s on the
  10-year-old laptop class machine (vs >1 h / 11 MB binary / 63 MB tree now).
- Tier 2 (additional ~15 packages incl. cmark/cmocka/jsoncpp/capstone/
  graphite2/libzip/libgit2/yaml-cpp/mimalloc/libx265/h2o/znc/librexgen/
  tesseract/karchive): +3-4 weeks, mostly per-package Find-stub and
  custom-command fixups, not evaluator rewrites.
- Tier 3+ (Qt-dependent, dolphin, llvm601, mysql, obs, ppsspp, cmake
  self-host): not estimated as a commitment; each is a separate project.
  Say the word per-package.

6. Gotchas (each with the chosen handling; object if wrong)
------------------------------------------------------------
G1. Empty prefix. Sabotage butch_prefix="" and real cmake treats
    -DCMAKE_INSTALL_PREFIX= (empty) ... also -DCMAKE_INSTALL_PREFIX=/. from
    awesome's recipe (comment in recipe: // breaks cmake). cmake-repl must:
    empty prefix stays empty (paths = /bin, /lib...), "/." normalizes to "",
    "/" also normalizes to "" (blog/5 + butch normalization). DESTDIR
    prepends without double slash. Q2 asks whether to also accept
    --prefix= style on our CLI (recommend: yes, alias).
G2. Multi-word CC/CXX (config.cross: CC="$triplet-gcc -L$R/lib -isystem
    $R/include"). Probes and rules must split CC on whitespace (first word =
    program, rest = leading flags) and never quote it as one path. Same for
    HOSTCC. CFLAGS order per blog/5: required, then target, then user
    CPPFLAGS/CFLAGS last. LDFLAGS last at link. pkg-config triplet guess:
    derive from $CC -dumpmachine (or CROSS_COMPILE) -> <triplet>-pkg-config
    if found in PATH, else $PKG_CONFIG, else pkg-config. Note: this uses
    -dumpmachine output only (allowed: it is compiler-reported, not uname).
G3. CMAKE_BUILD_TYPE / CMAKE_<LANG>_FLAGS_<CONFIG> / CMAKE_INSTALL_*_LIBDIR
    overrides. BUILD_TYPE ignored for flags (Q1). But scripts read
    CMAKE_BUILD_TYPE value in if()s (e.g. `if(NOT CMAKE_BUILD_TYPE)` defaults
    in wslay; hiawatha sets RelWithDebInfo unconditionally). So the variable
    must EXIST with a sane value: default empty; if script sets it, keep the
    string (lowercase comparisons in scripts are case-sensitive in places —
    keep as-is, do not normalize case). Flags_<CONFIG> variables: define
    empty. CMAKE_EXE_LINKER_FLAGS etc. (znc recipe passes them): fold into
    LDFLAGS (append; user wins). GNUInstallDirs ours: libdir=${prefix}/lib
    always (never lib64/lib32; sabotage patches prove lib64 is unwanted),
    FULL_ variants = prefix+rel, overridable by -DCMAKE_INSTALL_LIBDIR etc.
    and by -D<...>DIR recipe vars (hiawatha passes several FULL_ ones).
G4. Upstream Modules cannot be reused as-is. 358 .cmake files in
    cmake-3.31.8/Modules (9.5 MB); GNUInstallDirs.cmake alone is 456 lines
    and 3.0 (its home) does lib64 detection + multiarch — contradicts G3.
    FindPkgConfig.cmake is 1051 lines and does filesystem scanning.
    CMakePackageConfigHelpers is 690 lines. Plan: write our own small module
    library (modules/*.cmake shipped under share/cmake-repl/modules/):
    GNUInstallDirs (ours, ~80 lines), Checks (all Check* as thin wrappers
    over C probes — compile-only, never try_run; check_c_source_runs ->
    compile probe + assume-run-failure-> set var to compile result and warn
    once), FindPkgConfig replacement = direct pkg-config invocation wrapper
    exposing the same pkg_check_modules() interface (prefix_impl), Threads,
    PythonInterp/Python3-Interpreter (find python3 in PATH, else
    $PYTHON_EXECUTABLE; only probes `python3 -c` version print — host tool,
    allowed; mbedtls needs its path + version), plus per-package Find*.cmake
    stubs added incrementally (ZLIB, BZip2... via probe/pkg-config).
    include(<module>) resolution order: CMAKE_MODULE_PATH dirs, then
    ${CMAKE_CURRENT_SOURCE_DIR}/cmake (scripts do list(APPEND
    CMAKE_MODULE_PATH...) and include(cmake/GNUInstallDirs.cmake) relative —
    hiawatha vendors its own copy; relative include must win when the path
    contains a slash), then our share dir, then NO built-in fallback:
    unknown include() = FATAL_ERROR naming the module (fail loud, never
    silently skip — except include(CPack)/CTest/FeatureSummary which we stub
    as no-ops with a warning, since recipes/scripts include them for
    packaging features we do not implement).
G5. execute_process / try_compile / try_run. Tier-1 usage: mbedtls
    execute_process(python config.py get ...) (host-side query, benign) and
    execute_process(COMMAND ln -s ...) at configure time (replace with
    symlink creation in C), compiler -dumpversion queries (run host compiler
    — allowed; it is the configured program, not a target binary).
    Policy: execute_process runs the literal command via fork/exec (no shell
    unless COMMAND_EXPAND_LISTS etc. — keep simple: direct exec, capture
    stdout to OUTPUT_VARIABLE, honor RESULT_VARIABLE/ERROR_VARIABLE/
    OUTPUT_STRIP_TRAILING_WHITESPACE). try_compile: compile probe, never run
    unless CMAKE_CROSSCOMPILING is false (i.e. HOSTCC==CC and no
    CROSS_COMPILE) — actually simpler and blog/5-correct: try_compile =
    compile+link probe only, result = link success; try_run = FATAL_ERROR
    with explanation under cross, compile-probe-only natively. Scripts using
    check_*_source_runs get the compile result (documented divergence).
    ExternalProject_Add/FetchContent: FATAL_ERROR ("network/download during
    build is not supported by cmake-repl") — qt6 recipe already disconnects
    FetchContent; none of tier 1/2 needs it.
G6. -DCMAKE_NOT_USING_CONFIG_FLAGS=ON (19 recipes) and -DCMAKE_VERBOSE_MAKEFILE.
    In real cmake, NOT_USING_CONFIG_FLAGS suppresses the per-config flag
    variables (CMAKE_C_FLAGS_DEBUG etc.) — since we ignore build types
    entirely, accept and ignore. VERBOSE_MAKEFILE=ON: real effect is
    echoing full compile lines. Ours: V is make-time (make V=1). Accept the
    define; if ON at configure time, also set VERBOSE=1 default in
    config.mak (harmless, honors intent) — Q1 covers this.
G7. Link-order and duplicate practices: scripts repeat libraries
    (target_link_libraries(a x) in many subdirs), use plain -lm/-lpthread
    names, full paths from find_library, and $<LINK_ONLY:...>. Flatten +
    dedupe preserving first-occurrence order; static cycles: emit repeated
    once, document. Version scripts / LINK_DEPENDS_NO_SHARED etc.: accept
    properties, ignore with no warning (too noisy) — log at configure -v.
    SOVERSION/VERSION: shared lib file named lib<name>.so.<VERSION>, soname
    lib<name>.so.<SOVERSION>, symlink lib<name>.so at build or install
    (Q5), PREFIX/SUFFIX/OUTPUT_NAME properties honored (libcjson uses PREFIX
    for -static trick).
G8. file(GLOB ...) at configure time (libgit2, libuv tests). GLOB results are
    baked into the Makefile rule lists at configure time (like real cmake):
    adding a source file later requires re-configure. Acceptable, document.
    GLOB_RECURSE + FOLLOW_SYMLINKS: honor RECURSE, ignore FOLLOW_SYMLINKS
    difference (note in -v log). CONFIGURE_DEPENDS option: accept, ignore
    (we never re-run at build time by design).
G9. Generator expressions in the wild: libuv uses string(CONCAT is-msvc
    $<OR:$<C_COMPILER_ID:MSVC>,...>) and $<$<BOOL:${x}>:-flag> for every
    compiler-flag probe. Subset needed for tier 1 (section 5 list).
    $<CONFIG:...> evaluates against CMAKE_BUILD_TYPE string; since we ignore
    build types for flags, $<CONFIG:Debug> etc. resolve false unless the
    script set CMAKE_BUILD_TYPE (G3 keeps the string, so this is consistent).
    $<TARGET_FILE:t>/ $<TARGET_FILE_DIR:t> in custom commands: resolve to
    build-tree paths at configure time (target output known then). Nested
    genex inside list(APPEND ...) strings: expand at use site (compile/link
    line construction), not at set() time — cmake semantics: variables hold
    unexpanded genex text. Our evaluator: ${} expands at set/use per cmake
    rules; $<...> expands only in target-property/install/custom-command
    contexts. This split is the subtlest part; budgeted in section 5.
G10. install(EXPORT) + downstream config. Our emitted Targets files are
     minimal (Q6). Risk: a tier-2 package find_package()s a tier-1 package
     via its installed config (e.g. something consuming libuv's
     libuvConfig.cmake or cJSON's). Minimal Targets with IMPORTED_LOCATION +
     INTERFACE_INCLUDE_DIRECTORIES + INTERFACE_LINK_LIBRARIES as -l/plain
     names covers the observed shapes. Full Export-file fidelity (property
     sets, per-config locations) is out of scope until a consumer breaks.
G11. Nested projects / parent-scope vars: add_subdirectory inherits a COPY
     of parent vars at call time; set() in child does not propagate up
     (normal vars). Cache vars (set(... CACHE ...), option()) are global.
     PARENT_SCOPE: supported (one level + chained). CMAKE_PROJECT_NAME /
     PROJECT_NAME stack per project() call; PROJECT_SOURCE_DIR/BINARY_DIR
     per-directory current values. hiawatha does string(TOLOWER
     ${CMAKE_PROJECT_NAME} PROJECT_NAME) — note it overwrites PROJECT_NAME
     locally; must match real semantics or config.h paths break.
G12. ASM and generated sources: .S/.s via CC -c; .asm via CC -c as well
     (libx265's asm is GAS-syntax fed to gcc — works); .cc/.cpp/.cxx/.C/.hpp
     via CXX. Sources generated by custom commands in the binary dir:
     add_custom_command(OUTPUT ...) in subdir B1, consumed by target in B2:
     dependency = the OUTPUT file path; Makefile rule lives in the dir that
     declared it; cross-dir prerequisites handled by emitting the rule once
     at top level with full build-relative paths (all rules are emitted into
     the single top-level Makefile — no per-dir Makefiles, no recursion).
     Makefile must work with `make -C B -f Makefile` and with -j; use
     .NOTPARALLEL never; order-only prerequisites for generated headers.
G13. chroot test specifics: enter-chroot runs /bin/env -i with HOME=/root
     PATH=/local/bin:/bin. So CC/CXX/CFLAGS etc. must be passed explicitly
     via the env of the enter-chroot invocation (CONFIG=/root/sabotage-root/
     config ./enter-chroot cmake-repl ... with env vars exported in the
     outer shell are NOT inherited — env -i wipes them; pass them as
     arguments: ./enter-chroot /usr/bin/env CC=... CFLAGS=... ./cmake-repl).
     Inside, /bin/make is GNU make 3.82, /bin/gcc is gcc 11.5.0, /bin/sh is
     busybox ash (POSIX sh; generated Makefile recipes must be POSIX-sh safe:
     no bashisms; `install -D` exists? busybox install supports -D/-m yes in
     sabotage's coreutils/busybox flavor — verify during bring-up; fallback
     is mkdir -p + install -m or cp+chmod in the rule).
G14. cmake itself as a package (src/pkg/cmake): self-hosting is possible
     late (its CMakeLists uses generated kwsys headers + host tools built
     by custom commands; our HOSTCC per-target support would be exercised
     hard). Not required for the milestone; the recipe's own bootstrap path
     (./configure uses a bundled mini-cmake compiled by bootstrap.sh)
     suggests cmake-repl could even be judged by "can it configure cmake"
     as the final boss (Q8).
G15. Security/sandbox of probes: probe compiles invoke $CC with user flags
     — that is inherent (same as autoconf). No network ever. execute_process
     commands from scripts run as the configuring user (same trust as
     running the script). Lua sandbox: strip io/os/package from the global
     env scripts see; expose only registered cmake_* functions.

7. Test plan (no recipe changes; other agent owns src/pkg)
----------------------------------------------------------
Oracle method: for tier-1 packages, configure+build the same extracted
sources twice in the chroot — once with real /bin/cmake (opt/cmake, cmake
3.31.8 already installed in rootfs) and once with cmake-repl — with identical
CC/CFLAGS/LDFLAGS/prefix/DESTDIR, then compare: artifact lists (find +
ls -l for symlinks/sonames), `file` output, nm -D exported symbols for
shared libs, .pc file contents, and `make install` trees (diff -r). cJSON and
libuv already have real-cmake build trees in src/build/<pkg>/build to diff
against immediately (libcjson.so.1 etc.). Also: `make -j8` from clean,
`make -j1` from clean (parallel bugs), `make V=1` sanity, re-configure over
existing build dir, DESTDIR staging + filelist sanity (butch checks installed
paths under $butch_prefix — empty prefix case especially).
Cross smoke test: configure libcjson + libuv with CROSS_COMPILE set to a
musl-cross triplet if available (config.cross) or at minimum with a fake
multi-word CC ("gcc -m32"? no — use CC="gcc --sysroot=..." style multi-word
split test) to prove G2 splitting and no host-path leakage (grep generated
Makefile for /usr/include or host lib paths that came from scanning — must be
absent except inside CPPFLAGS passthrough).
butch integration test (only after tier-1 green standalone): build a copy of
the recipe flow manually (not modifying src/pkg): extract tarball to a temp
build root in chroot, run the recipe's exact cmake line with `cmake` replaced
by cmake-repl (PATH shim dir with a `cmake` symlink -> cmake-repl), make,
make install DESTDIR=... Verify the tree matches butch expectations
(filelist paths under empty prefix).

8. Decisions needed from you (Q1-Q8)
------------------------------------
Q1. Build types: confirm (a) CMAKE_BUILD_TYPE accepted, kept as a variable,
    never injects flags; (b) -DCMAKE_VERBOSE_MAKEFILE=ON also defaults
    VERBOSE=1 in config.mak; (c) CMAKE_<LANG>_FLAGS_<CONFIG> defined empty.
    [Assumed yes]
Q2. Prefix CLI: accept -DCMAKE_INSTALL_PREFIX (required compat) AND
    --prefix= as an alias, AND bare positional source dir + -S/-B? Empty
    prefix default when neither given: empty (sabotage-style) or /usr/local
    (autoconf default)? [Recommend: empty if unset AND env SABOTAGE_PREFIX
    unset... actually simpler: default empty; sabotage always passes it
    explicitly anyway. Confirm.]
Q3. Probe caching across re-configures: re-probe every run (no cache file),
    or cache in config.mak comments? [Recommend: re-probe; simpler, correct
    under changed env. Cost: seconds.]
Q4. Host tools: per-target HOSTCC property (add_library(... ) marked via
    set_target_properties(... HOST_COMPILER ON)?) vs second configure run
    (llvm601 HOST/ pattern). [Recommend: property, name it HOST_TOOLS or
    follow a made-up property — your call on the name; tier-2+ need it for
    code generators like librexgen's flex output? No—flex is external. The
    real need is packages compiling a generator with HOSTCC mid-build.]
Q5. Shared-lib symlinks: create libX.so -> libX.so.<soversion> at build
    time (real cmake does at install; build tree has libX.so.<ver> + symlink
    too in recent cmake). [Recommend: build time — consumers linking -lX in
    same tree need it.]
Q6. install(EXPORT): minimal Targets emission (recommend) vs no-op-with-
    warning vs full. [Recommend minimal.]
Q7. Tests: emit `test` target running add_test commands when
    enable_testing() was called, or omit entirely? Recipes never run tests.
    [Recommend emit simple test target; harmless.]
Q8. End goal for src/pkg/cmake: (a) replace the recipe to build cmake-repl
    instead (drop-in at distro level, eventually deleting the cmake package),
    (b) keep both, cmake-repl only for downstream, (c) self-host milestone
    required before switching any recipe? Note: you said do not change
    recipes (other agent). So Q8 is about the eventual direction only.
    [No assumption; tell me.]

Also confirm language: C + vendored Lua 5.2.4 (recommended) vs pure C.
And confirm Lua version pin 5.2 (not 5.3/5.4) — if you prefer 5.3, say so;
the evaluator code is version-insensitive except for a few idioms.

9. File layout proposed for cmake-repl/
----------------------------------------
cmake-repl/
  Makefile            plain GNU make; CC/CFLAGS respected; `make`, `make install`
  README.md           usage, blog/5 mapping, divergences (this report distilled)
  REPORT.md           this file
  src/main.c          CLI compat, env capture, temp dirs, output drivers
  src/probe.c/.h      compile/link/pkg-config probes (fork/exec $CC...)
  src/lua_engine.c    Lua state setup, cmake_* bindings, scope tables
  src/eval.lua        the CMake language implemented in Lua (embedded via
                      xxd-style generated .h at build time? NO — simpler:
                      luaL_loadfile from share dir at runtime + embedded
                      fallback string. Decide: embed as C string via a
                      small generator in the plain Makefile (od/xxd-free:
                      use a tiny C generator compiled first, or just ship
                      eval.lua and locate it relative to argv[0] +
                      $CMAKE_REPL_MODULE_PATH. Recommend shipped file —
                      editable without recompile, matches "flexibility".)
  src/emit.c          config.mak + Makefile + config.h emitters (C, walks
                      the tables Lua filled; or do emission in Lua? C keeps
                      output deterministic and dependency-free. Recommend C.)
  modules/            our GNUInstallDirs.cmake, Check*.cmake wrappers,
                      FindPkgConfig.cmake (pkg_check_modules impl),
                      FindThreads.cmake, FindPythonInterp.cmake, ...
                      FindZLIB/BZip2/... added per tier-2 need.
  lua-5.2.4/          vendored lua sources (src/*.c/*.h trimmed to lib+interp)
  tests/              tier-1 harness scripts (run in chroot), oracle diffs
Build: `make` in cmake-repl/ -> ./cmake-repl (+ modules/ found relative to
binary, so the tree builds/runs without install). `make install PREFIX=...`
installs bin + share/cmake-repl/modules + eval.lua.

10. Risks summary
-----------------
- Long tail is real: 54 packages, maybe 10 fall in tier 1-2 quickly, the rest
  drag (Qt/KDE/config-mode ecosystems). Mitigation: fail-loud stubs,
  per-package tiers, never silently misbuild.
- if() expression language + genex are where subtle wrong-builds hide
  (silent wrong flags worse than loud failure). Mitigation: oracle diffs vs
  real cmake per package (section 7), -v tracing mode logging every variable
  set and probe (like real cmake --trace, minimal).
- Scripts that run target binaries at configure time (check_*_runs in the
  wild) will diverge; we warn loudly once per script.
- Vendored Lua version pin: if a future package needs Lua 5.3 semantics in
  its own CMakeLists (it won't — Lua is our implementation detail, scripts
  never see Lua), no issue.

Bottom line: feasible. Tier 1 (9 packages incl. libcjson/libuv/hiawatha/
local lib stack) in ~4-6 weeks with C+vendored Lua, first package (libcjson)
building standalone in week 1-2 as proof. The main risks are evaluator
corner cases (G9 genex, G11 scoping), not the architecture. The generated
Makefile/config.mak design follows blog/5 directly: env-driven toolchain,
config.mak as the single persisted config, DESTDIR+prefix install, V=1,
-j-safe, no callback into cmake-repl, no filesystem scanning, no -isystem
hardcoding, no build-type flags, no network.

Awaiting your answers to Q1-Q8 + language confirmation before writing code.
End of report.
