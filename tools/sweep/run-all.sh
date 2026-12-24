#!/bin/sh
# Run packages through real and cfake modes; optionally diff and clean.
# Env: SWEEP_BASE, SWEEP_LOGS, SWEEP_DIFF=1, SWEEP_DIFF_SUBDIR=build,
#      SWEEP_DIFF_LIMIT=20, SWEEP_CLEAN=1, SWEEP_TIMEOUT, SWEEP_TIMEOUT_BIG
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
list=${1:-$here/cmake-pkgs.txt}
base=${SWEEP_BASE:-/tmp/sweep-cmake}
logs=${SWEEP_LOGS:-/tmp/sweep-cmake/logs}
mkdir -p "$logs"
rcfile="$logs/sweep-results.txt"
: > "$rcfile"

while IFS= read -r p || [ -n "$p" ]; do
  case "$p" in
    ""|\#*) continue ;;
  esac
  for m in real cfake; do
    case "$p" in
      qt4|qt5|qt6|llvm23) t=${SWEEP_TIMEOUT_BIG:-900} ;;
      *) t=${SWEEP_TIMEOUT:-240} ;;
    esac
    echo "=== $p $m start $(date)"
    SWEEP_TIMEOUT=$t SWEEP_BASE=$base SWEEP_LOGS=$logs "$here/run-one.sh" "$p" "$m"
    rc=$?
    printf "%s %s RC=%s\n" "$p" "$m" "$rc" | tee -a "$rcfile"
  done
  if [ -n "${SWEEP_DIFF:-}" ]; then
    sub=${SWEEP_DIFF_SUBDIR:-build}
    if [ -d "$base/work/$p/real/$sub" ] && [ -d "$base/work/$p/cfake/$sub" ]; then
      python3 "$here/../fake-tree-diff.py" "$base/work/$p/real/$sub" "$base/work/$p/cfake/$sub" \
        --limit "${SWEEP_DIFF_LIMIT:-20}" > "$logs/$p-diff-final.txt" 2>&1
      drc=$?
      printf "%s diff RC=%s\n" "$p" "$drc" | tee -a "$rcfile"
    else
      printf "%s diff SKIP missing %s\n" "$p" "$sub" | tee -a "$rcfile"
    fi
  fi
  if [ -n "${SWEEP_CLEAN:-}" ]; then
    rm -rf "$base/work/$p" "$base/stage/$p"
  fi
done < "$list"
