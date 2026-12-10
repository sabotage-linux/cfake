#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/pc"
for m in xft xinerama xfixes xcursor xrender; do printf 'prefix=/usr\nName: %s\nDescription: t\nVersion: 1.0\nLibs: -L/usr/lib -l%s\nCflags: -I/usr/include\n' "$m" "$m" > "$T/pc/$m.pc"; done
printf 'prefix=/usr\nName: x11\nDescription: t\nVersion: 1.0\nLibs: -L/usr/lib -lX11\nCflags: -I/usr/include\n' > "$T/pc/x11.pc"
mkdir -p "$T/inc/X11/Xft" "$T/inc/X11/extensions"
touch "$T/inc/X11/Xft/Xft.h" "$T/inc/X11/extensions/Xinerama.h" "$T/inc/X11/extensions/Xfixes.h" "$T/inc/X11/extensions/Xrender.h"
mkdir -p "$T/inc/X11/Xcursor"; touch "$T/inc/X11/Xcursor/Xcursor.h"
PKG_CONFIG_PATH="$T/pc" PKG_CONFIG_SYSTEM_INCLUDE_PATH="$T/inc" "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep "FXFT" "$T/conf.log"
grep -q "Xft_FOUND=TRUE" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "findx11-xft OK"
