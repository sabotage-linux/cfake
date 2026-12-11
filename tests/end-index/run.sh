#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
"$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -a -q "end-index OK count=3" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
if [ "${CFAKE_PROFILE:-}" = "1" ]; then :; fi
CFAKE_PROFILE=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b2" > "$T/conf2.log" 2>&1 || { cat "$T/conf2.log"; exit 1; }
grep -a "PROFILE kindx\|PROFILE kind " "$T/conf2.log" | head -20
python3 - "$T/conf2.log" <<'PY'
import re, sys
tot = 0.0
for line in open(sys.argv[1], errors="ignore"):
    m = re.search(r"PROFILE kindx? (\S+) n=\d+ t=([0-9.]+)", line)
    if m:
        tot += float(m.group(2))
print("kindx_sum=%.4f" % tot)
if tot > 5.0:
    print("kind sum too high, double charge suspected")
    sys.exit(1)
PY
echo "end-index OK"
