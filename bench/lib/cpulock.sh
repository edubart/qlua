# bench/lib/cpulock.sh -- sourced: keeps benchmarks and tests of all worktrees
# off each other's P-cores (CPUs 0-15).
#   cpulock bench        benchmarks: the P-cores for this process alone
#   cpulock tests CPUS   tests: nothing to lock unless CPUS has a P-core; then
#                        shared with other tests, never with a benchmark
# One flock per user and machine, held by an open descriptor: the kernel drops
# it when the process and the children it was running are gone, however they
# end.  A script started by a lock holder runs under the holder's lock
# (QLUA_CPULOCK), so nothing waits for its own parent; the wait is bounded
# (CPULOCK_WAIT seconds, then exit 75).
cpulock() {
  local how=-x f=/tmp/qlua-pcores-$UID.lock
  if [ "$1" = tests ]; then
    how=-s
    [ "$(taskset -c "$2" sh -c 'taskset -cp $$' | sed 's/.*: //; s/[-,].*//')" -lt 16 ] || return 0
  fi
  [ -z "${QLUA_CPULOCK:-}" ] || return 0
  exec {QLUA_CPULOCK}>>"$f" || exit 75
  if ! flock -n $how "$QLUA_CPULOCK"; then
    echo "cpulock: waiting for the P-cores ($f)" >&2
    flock -w "${CPULOCK_WAIT:-1800}" $how "$QLUA_CPULOCK" ||
      { echo "cpulock: P-cores still taken after ${CPULOCK_WAIT:-1800} s" >&2; exit 75; }
  fi
  export QLUA_CPULOCK
  [ "$1" = tests ] || ulimit -S -t 600   # a benchmark that hangs ends too
}
