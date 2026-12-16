#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
command -v ccache >/dev/null 2>&1 || { echo "SKIP no ccache"; exit 0; }
command -v g++ >/dev/null 2>&1 || { echo "SKIP no g++"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
export CC="ccache gcc" CXX="ccache g++"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "PRE=\|CXXFULL=" "$T/conf.log" | head -4
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { echo "make failed"; tail -n 20 "$T/make.log" | cut -c1-600; exit 1; }
grep -a -q "gen_value = 42" "$T/b/probe.pp" || { echo "probe.pp lacks expanded GEN_OK"; cat "$T/b/probe.pp" | tail -5 | cut -c1-400; exit 1; }
"$T/b/ccpreproc" || { echo "app rc nonzero"; exit 1; }
echo "ccache-preprocessor OK"
