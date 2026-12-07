#!/bin/sh
# Tier-1 bring-up harness. Usage (host or chroot):
#   sh tests/tier1.sh <pkg> [extra -D...]
# Configures with cmake-repl, builds (-j4), installs to a stage dir.
# Env: REPL=/path/to/cmake-repl, SRCDIR=/path/to/sources, WORK=/tmp/..
set -eu
PKG=$1; shift
REPL=${REPL:-cmake-repl/cmake-repl}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
SRCDIR=${SRCDIR:?set SRCDIR}
WORK=${WORK:-/tmp/tier1-$PKG}
rm -rf "$WORK"; mkdir -p "$WORK/build" "$WORK/stage"
cd "$WORK/build"
"$REPL" "$@" "$SRCDIR"
make -j4
make install DESTDIR="$WORK/stage"
echo "TIER1-OK $PKG stage=$WORK/stage"
find "$WORK/stage" | sort | head -40
