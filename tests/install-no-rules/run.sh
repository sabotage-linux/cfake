#!/bin/sh
set -eu
REPL=${1:-/root/sabotage-root/cfake/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -DCMAKE_INSTALL_PREFIX= -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
# empty prefix gates install() off: oracle generates no install target
grep -q "^install:" "$T/b/Makefile" && { echo "FAIL install rule present with empty prefix"; exit 1; }
make -C "$T/b" install > "$T/inst.log" 2>&1 && { echo "FAIL make install must fail"; cat "$T/inst.log"; exit 1; }
grep -q "No rule to make target" "$T/inst.log" || { echo "FAIL wrong failure"; cat "$T/inst.log"; exit 1; }
# non-empty prefix must still install
rm -rf "$T/b2"; mkdir -p "$T/b2"
"$REPL" -DCMAKE_INSTALL_PREFIX=/usr -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -q "^install:" "$T/b2/Makefile" || { echo "FAIL install rule missing with prefix"; exit 1; }
make -C "$T/b2" install DESTDIR="$T/stage" > "$T/inst2.log" 2>&1 || { cat "$T/inst2.log"; exit 1; }
test -f "$T/stage/usr/lib/libinr.a" || { echo "FAIL lib not installed"; find "$T/stage"; exit 1; }
echo "install-no-rules OK"
