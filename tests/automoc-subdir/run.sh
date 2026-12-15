#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
test -e "$T/b/CMakeFiles/automoc-subdir.dir/moc_recfilterdialog.cpp" || true
grep -q "moc_recfilterdialog" "$T/b/Makefile" || { echo "missing moc_recfilterdialog rule (subdir include not resolved)"; cat "$T/b/Makefile" | head -n 40; exit 1; }
make -C "$T/b" -s -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/automoc-subdir" || exit 1
echo PASS
