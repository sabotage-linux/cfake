#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
HAVE_ICU=OFF
if pkg-config --exists icu-uc 2>/dev/null; then HAVE_ICU=ON; fi
HAVE_XCB_CUR=OFF
if pkg-config --exists xcb-cursor 2>/dev/null; then HAVE_XCB_CUR=ON; fi
CFAKE_FIND_BASIC=1 "$REPL" -DHAVE_ICU=$HAVE_ICU -DHAVE_XCB_CUR=$HAVE_XCB_CUR -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "BG GLIB2=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "BG PCRE2=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
grep -q "BG XCB=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
if [ "$HAVE_ICU" = ON ]; then grep -q "BG ICU=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }; fi
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
echo "findpkg-basic-glob OK"
