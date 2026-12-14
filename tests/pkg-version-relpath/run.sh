#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
test -f "$T/b/demo-config-version.cmake" || { echo "missing build version file"; ls "$T/b"; exit 1; }
grep -q "2.5" "$T/b/demo-config-version.cmake" || { cat "$T/b/demo-config-version.cmake"; exit 1; }
make -C "$T/b" -j4 install DESTDIR="$T/stage" > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
found=$(find "$T/stage" -name demo-config-version.cmake | head -1)
test -n "$found" || { echo "missing installed version file"; find "$T/stage" -type f; exit 1; }
rm -rf "$T"
echo "pkg-version-relpath OK"
