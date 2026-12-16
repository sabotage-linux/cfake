#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
LUA_CPATH="/lib/lua/5.1/?.so;;" "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "export LUA_CPATH=" "$T/b/config.mak" >/dev/null || { echo "FAIL no export line"; cat "$T/b/config.mak" | head -20; exit 1; }
mkdir -p "$T/sub"
cat > "$T/sub/Makefile" <<'MKEOF'
include ../b/config.mak
all:
	$(Q)sh -c 'echo "CPATH=$$LUA_CPATH"'
MKEOF
OUT=$(make -C "$T/sub" -s 2>&1) || { echo "FAIL submake"; echo "$OUT"; exit 1; }
case "$OUT" in *"/lib/lua/5.1/?.so"*) ;; *) echo "FAIL submake cpath: $OUT"; exit 1;; esac
echo "env-export-config OK"
