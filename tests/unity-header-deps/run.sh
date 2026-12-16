#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
# Unity object must carry the forwarding header even though the
# unity text only names sub/part.cpp (WebKit UnifiedSource292 case).
grep -a "Unity00.cpp.o:" "$T/b/Makefile" | grep -a "ForwardingHeaders/pal/LogMacros.h" > /dev/null || { echo "unity obj lacks pal/LogMacros.h dep"; grep -a "Unity00.cpp" "$T/b/Makefile" | head -5 | cut -c1-600; exit 1; }
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { cat "$T/make.log"; exit 1; }
"$T/b/app" || { echo "app rc nonzero"; exit 1; }
echo "unity-header-deps OK"
