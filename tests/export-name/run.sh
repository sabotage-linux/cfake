#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "add_library(Vulkan::Headers INTERFACE IMPORTED)" "$T/b/VulkanHeadersConfig.cmake" || { echo "FAIL exported name"; cat "$T/b/VulkanHeadersConfig.cmake"; exit 1; }
echo "export-name OK"
