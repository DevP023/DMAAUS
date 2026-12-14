#!/usr/bin/env bash
# Runs the DMAAUS evaluation and keeps every log in results/<date_time>/.
#
#   sudo ./run_all.sh                       everything
#   sudo RUNS=10 REPEAT=20 ./run_all.sh     benchmark runs / detection repeats
#   sudo KS=/path/to/hello_loop.ks ./run_all.sh
#
# Read summary.txt first. A log, not this script, is the evidence for a claim.
set -u
set -m          # job control: without it, background jobs ignore Ctrl+C (SIGINT)

cd "$(dirname "$0")" || exit 1
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

RUNS=${RUNS:-10}
REPEAT=${REPEAT:-20}
DEBUGGER=${DEBUGGER:-ebpf_debugger_1.py}
USER_NAME=${SUDO_USER:-root}
KS=${KS:-$(find . -name hello_loop.ks -type f 2>/dev/null | head -n 1)}
OUT=results/run_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT" || exit 1
SUMMARY=$OUT/summary.txt
DPID=""

say()     { echo "$*" | tee -a "$SUMMARY"; }
as_user() { sudo -u "$USER_NAME" "$@"; }      # targets run as you, not as root
have()    { command -v "$1" >/dev/null 2>&1; }

start_debugger() {          # start_debugger <target name> <log file>
  python3 -u "$DEBUGGER" "$1" --mode=trace >"$2" 2>&1 &
  DPID=$!
  for _ in $(seq 1 120); do
    grep -q "Listening for process execution" "$2" && return 0
    kill -0 "$DPID" 2>/dev/null || break
    sleep 1
  done
  say "  FAILED: debugger did not start, see $2"
  stop_debugger
  return 1
}

stop_debugger() {
  [ -n "$DPID" ] || return 0
  sleep 3                                   # let it print what is queued
  for _ in $(seq 1 20); do                  # Ctrl+C can be swallowed mid-event
    kill -0 "$DPID" 2>/dev/null || break
    kill -INT "$DPID" 2>/dev/null
    sleep 2
  done
  kill -KILL "$DPID" 2>/dev/null
  wait "$DPID" 2>/dev/null
  DPID=""
}
trap 'stop_debugger; chown -R "$USER_NAME" results 2>/dev/null' EXIT
trap 'exit 130' INT TERM

# ---------------------------------------------------------------- environment
{
  date
  uname -r
  grep PRETTY_NAME /etc/os-release
  lscpu | grep 'Model name'
  free -h | grep Mem
  echo "governor: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)"
  echo "ptrace_scope: $(cat /proc/sys/kernel/yama/ptrace_scope 2>/dev/null)"
  python3 --version
  gcc --version | head -n 1
  strace -V 2>&1 | head -n 1
  have gdb && gdb --version | head -n 1
  dpkg -l | grep -i bpfcc
  echo "commit: $(as_user git rev-parse HEAD 2>/dev/null)"
  sha256sum "$DEBUGGER" ./*.c
} >"$OUT/environment.txt" 2>&1

grep -q "symbols_loaded" "$DEBUGGER" || say "WARNING: $DEBUGGER is missing the stack-name fix (old copy?)"

# ---------------------------------------------------------------- build
say "== build"
for p in dyn_deadlock dyn_exitlock dyn_timed dyn_slowcall dyn_thrash dyn_licensecheck; do
  extra=""
  case $p in dyn_deadlock|dyn_exitlock|dyn_timed) extra=-lpthread ;; esac
  as_user gcc -O0 -g -Wall -Wno-unused-result -o "$p" "$p.c" $extra >>"$OUT/build.log" 2>&1 \
    || { say "  FAILED to build $p, see build.log"; exit 1; }
done

# ---------------------------------------------------------------- detection
detect() {                  # detect <program> <seconds allowed> <expected reports>
  local p=$1 log=$OUT/detect_$1.log n
  start_debugger "$p" "$log" || return
  for i in $(seq 1 "$REPEAT"); do
    echo "  $p run $i/$REPEAT"
    timeout "$2" sudo -u "$USER_NAME" "./$p" </dev/null >/dev/null 2>&1
    sleep 2
  done
  stop_debugger
  n=$(grep -c "DEADLOCK DETECTED" "$log")
  say "  $p: $n reports in $REPEAT runs (expected $3)"
}
say "== deadlock detection"
detect dyn_deadlock 8 "$REPEAT"
detect dyn_exitlock 8 "$REPEAT"
detect dyn_timed 20 0

# ---------------------------------------------------------------- latency
say "== latency (dyn_slowcall)"
if start_debugger dyn_slowcall "$OUT/slowcall_dmaaus.log"; then
  as_user ./dyn_slowcall >"$OUT/slowcall_program.log" 2>&1
  stop_debugger
  grep "SLOW CALL" "$OUT/slowcall_dmaaus.log" | tee -a "$SUMMARY"
fi

# ---------------------------------------------------------------- other tools
say "== other tools on dyn_deadlock"
if have strace; then
  timeout 10 sudo -u "$USER_NAME" strace -f ./dyn_deadlock </dev/null >"$OUT/deadlock_strace.log" 2>&1
  say "  strace log saved"
fi
if have gdb; then
  ( sleep 6; pkill -INT -n -x dyn_deadlock ) &
  timeout 30 sudo -u "$USER_NAME" gdb -batch -ex run -ex "info threads" \
    -ex "thread apply all bt" -ex "print lock_a.__data.__owner" \
    -ex "print lock_b.__data.__owner" ./dyn_deadlock </dev/null >"$OUT/deadlock_gdb.log" 2>&1
  wait $! 2>/dev/null
  say "  gdb log saved"
fi

# ---------------------------------------------------------------- license check
say "== license check"
echo wrongkey | timeout 30 sudo -u "$USER_NAME" strace -f ./dyn_licensecheck >"$OUT/license_strace.log" 2>&1
have gdb && timeout 30 sudo -u "$USER_NAME" gdb -batch -ex run ./dyn_licensecheck </dev/null >"$OUT/license_gdb.log" 2>&1
if start_debugger dyn_licensecheck "$OUT/license_dmaaus.log"; then
  echo DEMO-1234 | as_user ./dyn_licensecheck >"$OUT/license_program.log" 2>&1
  stop_debugger
fi
for f in license_strace license_gdb license_program; do
  [ -f "$OUT/$f.log" ] && say "  $f: $(grep -aEo 'code 0x0[0-9]|License accepted' "$OUT/$f.log" | head -n 1)"
done

# ---------------------------------------------------------------- Kiteshield
say "== Kiteshield"
if [ -z "$KS" ] || [ ! -x "$KS" ]; then
  say "  SKIPPED: hello_loop.ks not found. Set KS=/full/path/hello_loop.ks"
else
  KS=$(readlink -f "$KS")
  sha256sum "$KS" >>"$OUT/environment.txt"
  timeout 60 sudo -u "$USER_NAME" strace -f "$KS" </dev/null >"$OUT/ks_strace.log" 2>&1
  have gdb && timeout 60 sudo -u "$USER_NAME" gdb -batch -ex run "$KS" </dev/null >"$OUT/ks_gdb.log" 2>&1

  # gdb attaching to the running payload (as root, so Yama is not the reason)
  as_user "$KS" >"$OUT/ks_attach_program.log" 2>&1 &
  KPID=$!
  sleep 5
  CHILD=$(pgrep -n -x "$(basename "$KS" | cut -c1-15)")
  if [ -n "$CHILD" ] && have gdb; then
    { grep -E "TracerPid|^Pid" "/proc/$CHILD/status"
      timeout 20 gdb -batch -p "$CHILD" </dev/null; } >"$OUT/ks_gdb_attach.log" 2>&1
  fi
  wait "$KPID" 2>/dev/null

  if start_debugger "$(basename "$KS")" "$OUT/ks_dmaaus.log"; then
    as_user "$KS" >"$OUT/ks_program.log" 2>&1
    stop_debugger
    grep -aE "forked|SLOW CALL|Hello from|^ +TOTAL" "$OUT/ks_dmaaus.log" | tee -a "$SUMMARY"
  fi
fi

# ---------------------------------------------------------------- benchmark
say "== benchmark ($RUNS runs per configuration)"
[ -f bench_results.csv ] && cp bench_results.csv "$OUT/bench_results_previous.csv"
bash ./bench_overhead.sh "$RUNS" 2>&1 | tee "$OUT/bench.log"
cp bench_results.csv "$OUT/bench_results.csv"
cp /tmp/bench_dmaaus.log "$OUT/bench_dmaaus.log" 2>/dev/null
sed -n '/^config  /,$p' "$OUT/bench.log" | grep -v lost >>"$SUMMARY"
lost=$(awk '/Possibly lost/ {n+=$3} END {printf "%d", n}' "$OUT/bench_dmaaus.log" 2>/dev/null)
say "event records lost in the benchmark (all $RUNS DMAAUS runs): ${lost:-unknown}"
say "== done: $OUT"
