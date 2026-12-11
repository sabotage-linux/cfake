#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b"
# timing: sequential sleepy probes would take >6s; parallel must stay fast
# use check_type_size parallel path + many deferred checks as the vehicle:
# measure wall for configure with CFAKE_PROFILE; assert wait_t small and
# parallel counters present. Sleep is injected via CC wrapper.
mkdir -p "$T/fakecc"
cat > "$T/fakecc/cc" <<'WEOF'
#!/bin/sh
sleep 0.35
exec ${REALCC:-cc} "$@"
WEOF
cat > "$T/fakecc/cxx" <<'WEOF'
#!/bin/sh
sleep 0.35
exec ${REALCXX:-c++} "$@"
WEOF
chmod +x "$T/fakecc/cc" "$T/fakecc/cxx"
export REALCC=$(command -v cc); export REALCXX=$(command -v c++)
start=$(date +%s)
CC="$T/fakecc/cc" CXX="$T/fakecc/cxx" CFAKE_JOBS=8 CFAKE_PROFILE=1 "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
end=$(date +%s)
wall=$((end-start))
cat "$T/conf.log" | grep -a "PROFILE" | head -30
grep -a -q "parallel.*maxrun\|PROFILE jobpool" "$T/conf.log" || { echo "FAIL no jobpool profile"; exit 1; }
grep -a "PROFILE jobpool" "$T/conf.log"
grep -a -q "maxrun=[2-8]" "$T/conf.log" || { echo "FAIL maxrun too low, no overlap"; exit 1; }
# 8 sleepy probes at 0.35s each: sequential >= 2.8s + overhead; parallel < 2s
# 10 jobs x 0.35s sleep + real compiles: parallel ~2s, serial ~5s+
if [ "$wall" -ge 5 ]; then echo "FAIL wall ${wall}s too slow, probes ran serial"; exit 1; fi
echo "parallel-probes OK wall=${wall}s"
