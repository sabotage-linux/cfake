# cfake

Drop-in replacement for CMake.

cfake reads a project's `CMakeLists.txt` files, evaluates them exactly the
way CMake does at configure time, and writes out the same two things a
Linux builder needs:

- `config.mak` - every cache variable, the toolchain, the install prefix
  and the per-target flags, as plain make variables.
- a standalone GNU `Makefile` - ready to be driven by the standard `make`.

The generated build files do not need cfake again. Apart from the cases
where a project itself asks for `cmake -P` at build time, the build is a
pure GNU make build from that point on.

cfake is written in C with an embedded Lua 5.2 evaluator. The binary has
no runtime dependency on the source tree or on any CMake files.

## Why

- Build software that ships CMakeLists.txt without installing CMake.
- Configure runs in a fixed, predictable environment: all toolchain
  information comes from environment variables, so the build can be
  driven from a script or inside a chroot.
- The result of a configuration is a normal `config.mak` plus `Makefile`
  that any make user can read, edit a variable in, and run.

## Building and installing

```sh
make
make install PREFIX=/usr/local DESTDIR=/tmp/stage
```

Options:

- `USE_SYSTEM_LUA=1 LUA_CFLAGS=... LUA_LIBS=...` builds against the
  system Lua instead of the vendored one.
- `USE_LUAJIT=1 LUAJIT_CFLAGS=... LUAJIT_LIBS=...` builds against
  LuaJIT.
- `LDFLAGS` defaults to `-static`, so the produced `cfake` binary runs
  inside a chroot and on other machines too.
- `make install` also installs `cmake` and `cpack` symlinks and the
  module directory `share/cfake/modules`.

## Usage

The command line is compatible with CMake; recipes that call
`cmake` work after replacing the program name.

```sh
cfake [options] [source-dir]
cfake -S src -B build -DNAME=value ...
cfake --prefix=/usr ...          # alias for -DCMAKE_INSTALL_PREFIX
```

Options that do not apply here (`-Wno-dev`, `-G <generator>`, `--trace`,
...) are accepted and ignored, so existing build scripts do not need to
be edited. Every `-DCMAKE_WHATEVER=value` is parsed and available to the
project.

The generated build is used with plain make:

```sh
cmake -S src -B build -DCMAKE_INSTALL_PREFIX=/usr
make -C build -j8          # add V=1 for the command lines
make -C build install DESTDIR=/tmp/stage
```

## Knob listing

A ccmake-like listing of everything the project lets you configure:

```sh
cfake --list-vars [-DNAME=value ...] [source-dir]
cfake -L ...                     # alias; --list-cache is also accepted
```

The project is evaluated exactly as for a configure run (probes
included), no build files are written, and one TSV line is printed per
knob:

```
NAME	TYPE	VALUE	KIND	DOC
```

- `TYPE` is `BOOL`, `STRING`, `PATH`, ...
- `VALUE` is the effective value: your `-D` wins, then the project
  default.
- `KIND` is `option` (from `option()`), `dependent` (from
  `cmake_dependent_option()`), `cache` (from `set(... CACHE ...)`),
  `define` (only given with `-D`), or `builtin` (cfake's own `CMAKE_*`
  knobs).
- `DOC` is the help text. When a knob has a known set of accepted values
  they are appended as `[a, b, ...]`.

## Toolchain and platform detection

Everything about the toolchain comes from the environment:

```
CC CXX HOSTCC HOSTCXX CPPFLAGS CFLAGS CXXFLAGS LDFLAGS
CROSS_COMPILE AR RANLIB STRIP LD NM OBJCOPY
PKG_CONFIG PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR
```

`CC`/`CXX` may be multi-word, for example
`"x86_64-linux-gnu-gcc -L/root/lib -isystem /root/include"`.
`CMAKE_BUILD_TYPE` is kept as a variable and does not add optimisation
flags; whatever `CFLAGS`/`CXXFLAGS` say is what the compiler gets.

The target platform is derived from the target compiler's own predefined
macros and `-dumpmachine`, never from `uname`:

- `CMAKE_SYSTEM_NAME`, `CMAKE_SYSTEM_PROCESSOR` describe the target.
- `CMAKE_HOST_SYSTEM_NAME`, `CMAKE_HOST_SYSTEM_PROCESSOR` describe the
  host (from `HOSTCC`).
- `UNIX`, `APPLE`, `WIN32`, `MINGW`, ... follow the target.
- `-DCMAKE_SYSTEM_NAME=...` on the command line marks the build as
  crossing, as a toolchain file would upstream.

Cross builds therefore work from flags alone: building with
`CC="gcc -m32"` or a cross compiler with a sysroot gives the right
answers without a toolchain file.

Feature probes compile and link small programs with the configured
compiler. They never execute the produced binary and never scan the
host filesystem for libraries.

## Packages, libraries and installs

`find_package()` uses package-specific `Find<name>.cmake` and
`<name>Config.cmake` files. `pkg-config` is consulted first; a direct
`-l<name>` link probe with the configured compiler is the fallback.
Compiler probes use your `CPPFLAGS`/`LDFLAGS`, so paths from a cross
toolchain stay authoritative.

`install(EXPORT ...)` writes a self-contained description of the
installed targets. Nothing about where a library lives is hardcoded and
no install prefix is baked in, so `DESTDIR` and cross builds stay
correct.

## cfake extensions

These knobs have no upstream CMake equivalent. Projects that use them
need cfake.

- `set_target_properties(<target> PROPERTIES HOST_TOOLS ON)` - build and
  link that target with `HOSTCC`/`HOSTCXX` and the host `ar`/`ranlib`.
  Useful for generator tools in a cross build. No second configure run
  is needed. `HOST_COMPILER ON` is accepted as an alias.
- `set_target_properties(<target> PROPERTIES
  INTERFACE_PKGCONFIG_MODULE <module>)` - add `pkg-config --libs`
  tokens for that module to the link line.
- `-DCMAKE_C_COMPILER_ID=CPROC -DCMAKE_C_COMPILER_SIMULATE_ID=GNU` (and
  the CXX pair) - declare a compiler's compatibility surface for
  bespoke compilers. Scripts see the given ID while GNU checks still
  pass through the simulated ID.

Environment knobs:

- `CFAKE_FIND_BASIC=ON` - prefer pkg-config and a direct `-l<name>`
  compiler probe over package-specific `Find`/config files; the files
  remain the fallback. Also read as a cache variable set with `-D`.
- `CFAKE_ALLOW_NETWORK=ON` - allow network downloads during configure
  and build (`file(DOWNLOAD)`, `ExternalProject_Add`, asset fetch
  scripts). Off by default: a build never touches the network.
- `CFAKE_VERBOSE=1` - echo every probe and pkg-config invocation on
  stderr.
- `CFAKE_SHARE=<dir>` - directory holding `modules/*.cmake`. Defaults
  to `<exe-dir>/../share/cfake`.

## Differences from CMake

- No network at configure time. `FetchContent`, `ExternalProject_Add`
  and `file(DOWNLOAD)` fail unless `CFAKE_ALLOW_NETWORK=ON`.
- `check_*_source_runs` and `try_run` use compile-only probes, which
  keeps cross builds safe.
- `file(GLOB)` results are fixed at configure time. Re-run cfake after
  adding source files.
- Per-config flag variables (`CMAKE_C_FLAGS_DEBUG`, ...) are empty;
  flags come from the environment.
- `GNUInstallDirs` uses `lib`, never `lib64`.
- The default install prefix is `/usr/local`. An explicitly empty
  `-DCMAKE_INSTALL_PREFIX=` stays empty; `/` and `/.` normalise to
  empty.

## Generated build files

- `config.mak` holds the cache, the toolchain and the install prefix.
  Changing a variable there and re-running `make` is a normal workflow.
- The `Makefile` has the usual targets: `all`, `install`, `clean`,
  `test`, plus per-target rules. `make V=1` prints the full command
  lines.
- When a project's custom command asks for `cmake -P`, the rule runs
  `$(CFAKE_EXECUTABLE)`, which `config.mak` points at the cfake binary
  used for the configuration.
