#!/bin/sh
# Build one package in real-CMake or cfake sweep mode.
# Usage: SWEEP_BASE=/dev/shm/sweep-cmake tools/sweep/run-one.sh <pkg> <real|cfake>
pkg=$1
mode=$2
[ -n "$pkg" ] && [ -n "$mode" ] || {
  echo "usage: $0 <pkg> <real|cfake>" >&2
  exit 2
}
case "$mode" in
  real|cfake) ;;
  *) echo "run-one: mode must be real or cfake" >&2; exit 2 ;;
esac

here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
base=${SWEEP_BASE:-/tmp/sweep-cmake}
logs=${SWEEP_LOGS:-/tmp/sweep-cmake/logs}
root=$base/work/$pkg/$mode
stage=$base/stage/$pkg/$mode
src=${BUILD_SCRIPTS:-/src/build}/build_${pkg}.sh
[ -f "$src" ] || { echo "run-one: missing $src" >&2; exit 2; }

mkdir -p "$logs" "$base/work" "$base/stage"
rm -rf "$root" "$stage"
mkdir -p "$root" "$root/filelists" "$stage"
bs=$root/build-${pkg}.sh
python3 - "$src" "$bs" "$mode" "$pkg" "$root" <<'PY'
import sys
src, bs, mode, pkg, root = sys.argv[1:]
s = open(src).read()
if "export S=/src\n" not in s:
    raise SystemExit("build script does not contain export S=/src")
s = s.replace("export S=/src\n", "export S=%s\n" % root, 1)
# Skip post-build relocation, filelists, hooks and packaging; keep build+install.
s = s.replace("trap - EXIT\nset +e\n", "trap - EXIT\nexit 0\nset +e\n", 1)
open(bs, "w").write(s)
PY
chmod +x "$bs"

export A=x86_64 K=/src/KEEP C=/src/tarballs S="$root" R=/ STAGE=1 MAKE_THREADS=8
export PATH="$here/bin-$mode:$PATH"
export CC=/cfake/tools/fakecc CXX=/cfake/tools/fake++ HOSTCC=/cfake/tools/fakecc HOSTCXX=/cfake/tools/fake++
export butch_staging_dir="$stage"
export butch_do_compress_manpages=false butch_do_delete_libtool_archives=false butch_do_separate_debug_info=false
unset FAKE_CC
timeout "${SWEEP_TIMEOUT:-240}" sh "$bs" < /dev/null > "$logs/${pkg}-${mode}.log" 2>&1
rc=$?
echo "$mode RC=$rc"
exit $rc
