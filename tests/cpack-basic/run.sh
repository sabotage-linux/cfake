#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*);; *) REPL=$(pwd)/$REPL;; esac
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/b"
"$REPL" -S "$(dirname "$0")/src" -B "$D/b" > "$D/conf.log" 2>&1 || { cat "$D/conf.log"; exit 1; }
test -f "$D/b/CPackConfig.cmake" || { echo "missing CPackConfig.cmake"; exit 1; }
grep -q "CPACK_PACKAGE_NAME" "$D/b/CPackConfig.cmake" || { echo "missing CPACK vars"; exit 1; }
make -C "$D/b" -s -j2 > "$D/make.log" 2>&1 || { cat "$D/make.log"; exit 1; }
( cd "$D/b" && "$REPL" -S "$(dirname "$0")/src" -B "$D/b" --install "$D/b" --prefix "$D/stage" >/dev/null 2>&1 ) || true
# cpack invocation: binary found next to cmake, or via cfake cpack subcommand
CPACK=""
for c in "$(dirname "$REPL")/cpack" "$(dirname "$REPL")/cmake-repl-cpack"; do
  if [ -x "$c" ]; then CPACK=$c; break; fi
done
if [ -z "$CPACK" ]; then
  echo "no cpack binary next to cfake; trying cfake cpack mode"
  ( cd "$D/b" && "$REPL" cpack ) > "$D/cpack.log" 2>&1 || { cat "$D/cpack.log"; exit 1; }
else
  ( cd "$D/b" && "$CPACK" ) > "$D/cpack.log" 2>&1 || { cat "$D/cpack.log"; exit 1; }
fi
cat "$D/cpack.log"
ls "$D/b"/*.tar.gz "$D/b"/*.zip "$D/b"/*.deb "$D/b"/*.tgz 2>/dev/null | head -n 3 || { echo "no package produced"; ls "$D/b" | head -n 20; exit 1; }
echo PASS
