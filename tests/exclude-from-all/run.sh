#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a "EXCLUDE_FROM_ALL=" "$T/conf.log" | head -3
ALL=$(grep -a -m1 "^all:" "$T/b/Makefile")
echo "all line: $ALL" | cut -c1-300
case "$ALL" in *main_app*) ;; *) echo "FAIL main_app not in all"; exit 1;; esac
case "$ALL" in *opt_app*) echo "FAIL opt_app in all"; exit 1;; esac
case "$ALL" in *opt_lib*) echo "FAIL opt_lib in all"; exit 1;; esac
case "$ALL" in *opt_custom*) echo "FAIL opt_custom in all"; exit 1;; esac
case "$ALL" in *main_custom*) ;; *) echo "FAIL main_custom not in all"; exit 1;; esac
make -C "$T/b" -j2 > "$T/make.log" 2>&1 || { tail -15 "$T/make.log" | cut -c1-600; exit 1; }
test -x "$T/b/main_app" || { echo "FAIL main_app missing"; exit 1; }
test -x "$T/b/opt_app" && { echo "FAIL opt_app built by default"; exit 1; }
test -e "$T/b/libopt_lib.a" && { echo "FAIL opt_lib built by default"; exit 1; }
make -C "$T/b" "$T/b/opt_app" -j2 >> "$T/make.log" 2>&1 || { tail -15 "$T/make.log" | cut -c1-600; exit 1; }
test -x "$T/b/opt_app" || { echo "FAIL opt_app not built on demand"; exit 1; }
echo "exclude-from-all OK"
