# AGENTS.md - cfake maintenance

## Repo and workflow
- The canonical cfake source lives on the build host at /cfake. Edit
  and commit there; do not keep local copies of the tree.
- Build with `cd /cfake && make -j8`. Check Lua syntax with
  `/opt/lua52/bin/luac5.2 -p /cfake/src/eval.lua` before building.
- Use `/cfake/cfake` for cfake tests and `/opt/cmake/bin/cmake` for
  real CMake. `/usr/bin/cmake` is usually an older installed copy.
- The remote shell has BusyBox grep/find (no GNU --include/--quit).
- Run the host suite with:
  `cd /cfake; fails=""; for d in tests/*/; do [ -f "$d/run.sh" ] || continue; n=$(basename "$d"); timeout 60 sh "$d/run.sh" /cfake/cfake >/tmp/ts-$n.log 2>&1 || fails="$fails $n"; done; echo "FAILS:$fails"`
  The current baseline failures are `custom-args dl-libs
  find-xcb-cursor install-relative`; do not add new failures.
- Commit rules follow /AGENTS.md: lowercase
  `subsystem: verb phrase` subject, body lines under 70 columns,
  separate commits for distinct concerns.
- `tools/fakecc` and `tools/fake++` are generated binaries and are
  ignored; only `tools/fakecc.c` is tracked.

## Problem scope and policies
- cfake must make ordinary CMake projects configure and build
  without package-specific workarounds. Fix general CMake/toolchain
  behavior rather than special-casing a package.
- `REAL_CC` selects the real compiler for probes; `FAKE_CC` enables
  compiler hijacking through `tools/fakecc` / `tools/fake++`.
- Generated Makefiles must use build-relative paths so configured
  trees stay relocatable and buildable outside the chroot.
- Resolve pkg-config in this order: CMake `PKG_CONFIG_EXECUTABLE` if
  set, else `$PKG_CONFIG`, else `pkg-config` from PATH if available.
- Custom `Find*.cmake` modules must never hardcode include or library
  paths. Use the detected pkg-config executable for metadata/flags, or
  compiler probes (`$CC` / `check_library_exists` / `check_compile`)
  for simple modules. Use generic `find_path` suffixes or compiler
  header probes, and let `find_library`/link probes use the configured
  compiler.
- FindThreads policy: always expose `-pthread` on `Threads::Threads`
  for both compile options and link libraries.
- `pkg_check_modules` must set `<prefix>_LINK_LIBRARIES` to resolved
  absolute paths.
- The tree diff helper `tools/fake-tree-diff.py` compares real CMake
  and cfake artifact trees. It normalizes embedded tree paths, compares
  compile flags and link inputs as sets, and reports remaining
  artifact/flag differences.

## Known evaluator behavior worth remembering
- Source file properties are per absolute path; relative keys resolve
  against the source dir if the file exists there, otherwise the binary
  dir.
- Real CMake `$<TARGET_PROPERTY:tgt,COMPILE_DEFINITIONS/COMPILE_OPTIONS>`
  includes effective link-interface flags in `tgt` context.
  Evaluating `$<TARGET_PROPERTY:P,COMPILE_OPTIONS/COMPILE_DEFINITIONS>`
  marks P's link-interface closure visited, suppressing overlapping
  link-interface options/defs from the outer target.
- `find_path` on a header should derive the compiler include dir via
  `$CC -E -H` and strip the header relative subpath; prefer that over
  pkg-config `-I` hints when both exist.
- `find_library` uses compiler `-print-file-name` existence even when
  linking a probe would fail from transitive dependencies.
- OBJECT libraries expose individual objects via `_OUT`, not combined
  archive output.
- Build rpath-link entries come from transitive shared dependencies of
  directly linked shared libraries, not only direct libraries.
- Autogen `mocs_compilation.cpp` is skipped for PCH when the target has
  no non-generated C/C++ source file (CMake behavior verified with a
  minimal AUTOMOC project).
- Intentional differences in the Qt6 tree diff: extra `-pthread`
  flags, rpath ordering/double-colon details, archive member order, and
  some object binary sizes. Package-specific differences must still be
  investigated for a general root cause.
