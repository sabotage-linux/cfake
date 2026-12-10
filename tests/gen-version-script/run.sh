#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/git-version.cpp" || { echo "no git-version.cpp"; ls "$T/b"; exit 1; }
grep -q 'PPSSPP_GIT_VERSION = "9.9"' "$T/b/git-version.cpp" || { cat "$T/b/git-version.cpp"; exit 1; }
echo "gen-version-script OK"
