#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/real/pkg" "$T/bin"
ln -s "$T/real/pkg" "$T/linkdir_pkg_link"
mkdir -p "$T/b"
# linkdir/pkg is a symlink to real/pkg; orig/pkg is a symlink to same.
ln -sfn "$T/real/pkg" "$T/orig_link"
mkdir -p "$T/origdir"
ln -sfn "$T/real/pkg" "$T/origdir/pkg"
ln -sfn "$T/real/pkg" "$T/linkdir"
# point test paths at temp links via env-free fixed names: use $T paths through -D? simple: rewrite CMakeLists paths
sed -i "s|/linkdir/pkg|$T/linkdir/pkg|g; s|/orig/pkg|$T/origdir/pkg|g" "$T/b/CMakeLists.txt" 2>/dev/null || true
# The test CMakeLists uses fixed /linkdir and /orig; create them in $T and pass via symlink at /tmp fixed names is invasive.
# Instead run with paths substituted into a copy.
cp -r "$(dirname "$0")/src" "$T/src"
sed -i "s|/linkdir/pkg|$T/linkdir/pkg|g; s|/orig/pkg|$T/origdir/pkg|g; s|/real/pkg|$T/real/pkg|g" "$T/src/CMakeLists.txt"
mkdir -p "$T/linkdir"
ln -sfn "$T/real/pkg" "$T/linkdir/pkg"
"$REPL" -S "$T/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "curr=\[$T/real/pkg\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "gfc-realpath OK"
