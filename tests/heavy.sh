#!/usr/bin/env bash
# Tests for bin/heavy: exclusion between two processes, exit code and output,
# clean-up of every child, a holder killed -9 frees the slot, the lease, nested.
# Needs only what heavy needs, so it runs inside Claude Code's sandbox too.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
heavy=$root/bin/heavy
tmp=$(mktemp -d "${TMPDIR:-/tmp}/heavy-test.XXXXXX")
bg=""
cleanup() {
  # Only processes this test started: the pids it recorded.
  for p in $bg; do kill -KILL "$p" 2>/dev/null; done
  for f in "$tmp"/*.pid; do
    [ -e "$f" ] && kill -KILL "-$(cat "$f")" "$(cat "$f")" 2>/dev/null
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
fail=0 total=0
section() { echo "-- $1 ($((SECONDS))s)"; }

export HEAVY_DIR=$tmp/slot HEAVY_NO_GATE=1 HEAVY_GRACE=1 MEMORY_GUARD_STATE=$tmp/none
unset HEAVY_HOLDER

ok() { # ok <description> <condition command...>
  local d=$1
  shift
  total=$((total + 1))
  if ! "$@"; then
    echo "FAIL: $d"
    fail=$((fail + 1))
  fi
}

wait_for() { # wait_for <seconds> <command...>: polls until the command succeeds
  local n=$(($1 * 10))
  shift
  while [ "$n" -gt 0 ]; do
    "$@" && return 0
    sleep 0.1
    n=$((n - 1))
  done
  return 1
}

# shellcheck disable=SC2053
matches() { [[ $1 == $2 ]]; }
gone() { ! kill -0 "$1" 2>/dev/null; }
rec() { sed -n "s/^$1=//p" "$HEAVY_DIR/holder" 2>/dev/null | head -n 1; }
has_file() { [ -s "$1" ]; }
holder_ready() { [ -n "$(rec pgid)" ] && [ -s "$tmp/job.pid" ]; }
free_slot() { lockf -k -t 0 "$HEAVY_DIR/slot.lock" true 2>/dev/null; }

# --- exit code, output, arguments --------------------------------------------------
out=$("$heavy" echo "hello world")
ok "output passes through" [ "$out" = "hello world" ]
"$heavy" sh -c 'exit 7'
ok "the job's exit code is heavy's" [ $? -eq 7 ]
"$heavy" nosuchcommand 2>/dev/null
ok "a missing command is exit 127" [ $? -eq 127 ]
out=$("$heavy" sh -c 'echo err >&2; echo out' 2>&1)
ok "stdout and stderr both pass through" [ "$out" = "$(printf 'err\nout')" ]
out=$(echo piped | "$heavy" cat)
ok "stdin passes through" [ "$out" = piped ]
out=$("$heavy" 'echo one && echo two')
ok "one quoted string runs through bash -c" [ "$out" = "$(printf 'one\ntwo')" ]
out=$("$heavy" --status)
ok "status of a free slot" [ "$out" = free ]

section "exclusion between two processes"
# --- exclusion between two processes ------------------------------------------------
export HEAVY_WAIT=15
: >"$tmp/order"
"$heavy" sh -c "echo a-start >>$tmp/order; sleep 2; echo a-end >>$tmp/order" &
bg="$bg $!"
wait_for 5 has_file "$tmp/order"
"$heavy" sh -c "echo b-start >>$tmp/order; sleep 0.5; echo b-end >>$tmp/order" 2>/dev/null &
bg="$bg $!"
wait
ok "two jobs never overlap" [ "$(tr '\n' ' ' <"$tmp/order")" = "a-start a-end b-start b-end " ]

section "busy: bounded wait"
# --- busy: bounded wait, a message that names the holder ------------------------------
export HEAVY_WAIT=2
"$heavy" sh -c "echo \$\$ >$tmp/job.pid; sleep 30" &
holder=$!
bg="$bg $holder"
wait_for 5 holder_ready
out=$("$heavy" echo second 2>&1)
rc=$?
ok "a busy slot fails with exit 75" [ "$rc" -eq 75 ]
ok "the message names the holder's command" matches "$out" "*sleep 30*"
ok "and its directory" matches "$out" "*$PWD*"
out=$("$heavy" --status)
ok "status names the holder" matches "$out" "held by*sleep 30*"

section "the whole group goes down"
# --- the whole group goes down with heavy (SIGTERM to heavy) ----------------------------
jobpid=$(cat "$tmp/job.pid")
kill -TERM "$holder"
wait_for 6 gone "$holder"
ok "SIGTERM to heavy ends it" gone "$holder"
ok "the job is gone with it" wait_for 6 gone "$jobpid"
ok "the slot is free again" wait_for 6 free_slot
rm -f "$tmp/job.pid"

section "a job's own children"
# --- a job's own children and background children are cleaned up ------------------------
set -m # job control: the job gets its own process group, as a terminal's foreground job does
"$heavy" sh -c "sleep 60 & echo \$! >$tmp/child.pid; echo \$\$ >$tmp/job.pid; wait" &
holder=$!
set +m
bg="$bg $holder"
wait_for 5 has_file "$tmp/child.pid"
child=$(cat "$tmp/child.pid")
jobpid=$(cat "$tmp/job.pid")
kill -INT -- "-$holder" # what Ctrl-C does: SIGINT to the foreground group
wait "$holder" 2>/dev/null
ok "Ctrl-C ends the job" wait_for 6 gone "$jobpid"
ok "Ctrl-C leaves no child behind" wait_for 6 gone "$child"
rm -f "$tmp/job.pid"

"$heavy" sh -c "sleep 60 & echo \$! >$tmp/child.pid; exit 3"
rc=$?
child=$(cat "$tmp/child.pid")
ok "a job that exits leaves no child behind" wait_for 6 gone "$child"
ok "and its exit code is kept" [ "$rc" -eq 3 ]

section "a holder killed -9"
# --- a holder killed -9 frees the slot ------------------------------------------------------
for victim in inner lockf; do
  rm -f "$tmp/job.pid"
  "$heavy" sh -c "echo \$\$ >$tmp/job.pid; sleep 120" &
  holder=$!
  bg="$bg $holder"
  wait_for 5 holder_ready
  jobpid=$(cat "$tmp/job.pid")
  case $victim in
    inner) target=$(rec inner) ;;
    lockf) target=$(rec lockf) ;;
  esac
  kill -KILL "$target"
  ok "kill -9 of the $victim process frees the slot" wait_for 6 free_slot
  ok "kill -9 of the $victim process takes the job down" wait_for 6 gone "$jobpid"
  wait "$holder" 2>/dev/null
  "$heavy" true
  ok "a new job runs after kill -9 of the $victim process" [ $? -eq 0 ]
done

section "the lease"
# --- the lease ----------------------------------------------------------------------------
rm -f "$tmp/job.pid"
HEAVY_LEASE=2 "$heavy" sh -c "echo \$\$ >$tmp/job.pid; sleep 60" 2>"$tmp/lease.err"
rc=$?
ok "a job past its lease is stopped with exit 124" [ "$rc" -eq 124 ]
ok "and the message says why" grep -q 'lease' "$tmp/lease.err"
ok "and the job is gone" wait_for 4 gone "$(cat "$tmp/job.pid")"
ok "and the slot is free" free_slot

section "nested:"
# --- nested: a heavy inside a heavy job just runs ---------------------------------------------
out=$("$heavy" sh -c "'$heavy' echo inner-ran")
ok "a nested heavy runs its command" [ "$out" = inner-ran ]
out=$("$heavy" sh -c "'$heavy' sh -c \"'$heavy' echo deep\"")
ok "and so does a heavy nested twice" [ "$out" = deep ]
# an env var copied from a job that ended is not a pass
"$heavy" true
stale=$(rec inner).$(rec start)
rm -f "$tmp/job.pid"
"$heavy" sh -c "echo \$\$ >$tmp/job.pid; sleep 4" &
bg="$bg $!"
wait_for 5 holder_ready
HEAVY_HOLDER=$stale HEAVY_WAIT=1 "$heavy" echo stale 2>/dev/null
ok "a stale HEAVY_HOLDER does not bypass the lock" [ $? -eq 75 ]
wait

section "the memory gate"
# --- the memory gate ------------------------------------------------------------------------------
unset HEAVY_NO_GATE
now=$(date +%s)
printf 'epoch=%s\ntotal_mb=9500\nlimit_mb=11000\ngate_mb=9000\nlevel_gate=0\n' "$now" >"$tmp/state"
MEMORY_GUARD_STATE=$tmp/state "$heavy" echo started 2>"$tmp/gate.err"
ok "a job is not started over the start gate (exit 3)" [ $? -eq 3 ]
ok "and the message says what to do" grep -q 'Stop the servers' "$tmp/gate.err"
printf 'epoch=%s\ntotal_mb=5000\nlimit_mb=11000\ngate_mb=9000\nlevel_gate=0\n' "$now" >"$tmp/state"
out=$(MEMORY_GUARD_STATE=$tmp/state "$heavy" echo started)
ok "a job starts under it" [ "$out" = started ]
printf 'epoch=%s\ntotal_mb=9500\nlimit_mb=11000\ngate_mb=9000\nlevel_gate=0\n' "$((now - 600))" >"$tmp/state"
out=$(MEMORY_GUARD_STATE=$tmp/state "$heavy" echo started)
ok "a state the guard stopped writing is not trusted" [ "$out" = started ]

echo "heavy: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
