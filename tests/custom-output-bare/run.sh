#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
make -C "$T/b" -j4 > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
test -f "$T/b/something_that_never_exists" || { echo "stamp missing"; ls "$T/b"; exit 1; }
# In-tree form: cwd is the build dir, source is absolute, no -B. This used
# to emit an absolute rule target and a bare dependency, so make found
# no rule for the bare stamp name.
SRCABS=$(cd "$(dirname "$0")/src" && pwd)
mkdir -p "$T/b2"
(cd "$T/b2" && "$REPL" "$SRCABS" > "$T/conf2.log" 2>&1) || { cat "$T/conf2.log"; exit 1; }
make -C "$T/b2" -j4 > "$T/build2.log" 2>&1 || { cat "$T/build2.log"; exit 1; }
test -f "$T/b2/something_that_never_exists" || { echo "stamp missing in-tree"; ls "$T/b2"; exit 1; }
echo "custom-output-bare OK"
