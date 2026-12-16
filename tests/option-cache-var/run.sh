#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b1" "$T/b2"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b1" -DUSE_BUNDLED=OFF > "$T/c1.log" 2>&1 || { cat "$T/c1.log"; exit 1; }
grep -a "USE_BUNDLED=\[OFF\]" "$T/c1.log" >/dev/null || { echo "pass1 USE_BUNDLED not OFF"; grep -a USE_BUNDLED "$T/c1.log" | head -4; exit 1; }
grep -a "USE_BUNDLED_GPERF=\[OFF\]" "$T/c1.log" >/dev/null || { echo "pass1 GPERF not OFF"; exit 1; }
grep -a "GPERF OFF-OK" "$T/c1.log" >/dev/null || { echo "pass1 branch wrong"; exit 1; }
# pass2: same build dir, no -D. Cache OFF must persist.
"$REPL" -S "$(dirname "$0")/src" -B "$T/b1" > "$T/c2.log" 2>&1 || { cat "$T/c2.log"; exit 1; }
grep -a "USE_BUNDLED=\[OFF\]" "$T/c2.log" >/dev/null || { echo "pass2 USE_BUNDLED not OFF"; grep -a USE_BUNDLED "$T/c2.log" | head -4; exit 1; }
grep -a "USE_BUNDLED_GPERF=\[OFF\]" "$T/c2.log" >/dev/null || { echo "pass2 GPERF not OFF"; exit 1; }
grep -a "GPERF OFF-OK" "$T/c2.log" >/dev/null || { echo "pass2 branch wrong"; exit 1; }
# fresh dir no -D: defaults ON
"$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/c3.log" 2>&1 || { cat "$T/c3.log"; exit 1; }
grep -a "USE_BUNDLED=\[ON\]" "$T/c3.log" >/dev/null || { echo "fresh USE_BUNDLED not ON"; exit 1; }
grep -a "MYOPT shadow-on=\[ON\]" "$T/c3.log" >/dev/null || { echo "MYOPT shadow lost"; grep -a MYOPT "$T/c3.log" | head -4; exit 1; }
grep -a "MYOPT2 shadow-off=\[OFF\]" "$T/c3.log" >/dev/null || { echo "MYOPT2 shadow lost"; exit 1; }
echo "option-cache-var OK"
