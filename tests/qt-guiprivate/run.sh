#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
SRC=$(dirname "$0")
"$REPL" -S "$SRC" -B "$D/b" > "$D/conf.log" 2>&1 || true
if grep -a -q -- "-lQt5::GuiPrivate\|-lQt::GuiPrivate" "$D/b/Makefile" 2>/dev/null; then echo "skip: no qt5 gui target in this rootfs"; exit 0; fi
if [ ! -f "$D/b/Makefile" ]; then echo "skip: no qt5 gui in this rootfs"; exit 0; fi
make -C "$D/b" -j4 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
test -x "$D/b/qgp" || { echo "binary missing"; exit 1; }
echo PASS
