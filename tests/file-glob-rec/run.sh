#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
printf 'xx^@needle-one\000yy needle-two\000zz\001' > "$T/b/blob.bin"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "tree/a.txt" "$T/conf.log" || { echo "missing a.txt"; cat "$T/conf.log"; exit 1; }
grep -q "tree/sub/b.txt" "$T/conf.log" || { echo "missing b.txt"; exit 1; }
grep -q "tree/sub/deep/c.txt" "$T/conf.log" || { echo "missing c.txt"; exit 1; }
if grep -q "linkdir" "$T/conf.log"; then echo "descended symlink dir"; exit 1; fi
if grep -q "link.txt" "$T/conf.log"; then echo "included symlink file"; exit 1; fi
if grep -q "notxt" "$T/conf.log"; then echo "included md file"; exit 1; fi
grep -q "FGR rel=\[a.txt;sub/b.txt;sub/deep/c.txt\]" "$T/conf.log" || { echo "rel mismatch"; cat "$T/conf.log"; exit 1; }
grep -q "FGR n=2" "$T/conf.log" || { echo "strings count mismatch"; cat "$T/conf.log"; exit 1; }
make -C "$T/b" -s -j2 >/dev/null
"$T/b/t"
echo "file-glob-rec OK"
