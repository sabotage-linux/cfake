#!/bin/sh
set -eu
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
/root/sabotage-root/cfake/cfake -S /root/sabotage-root/cfake/tests/dl-libs -B "$D/b" >/dev/null 2>&1 || { echo "configure failed"; exit 1; }
grep -a "CMAKE_DL_LIBS" "$D/b/config.mak" >/dev/null || { echo "CMAKE_DL_LIBS not in config.mak"; exit 1; }
make -C "$D/b" -j4 >/tmp/dl-make.log 2>&1 || { echo "make failed"; cat /tmp/dl-make.log 2>&1 | tail -n 5; exit 1; }
test -x "$D/b/dlt" || { echo "binary missing"; exit 1; }
echo PASS
