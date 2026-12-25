#!/usr/bin/env bash
# Tests for bin/memory-guard with throwaway processes this test starts itself,
# in a fake floor directory, under a fake "Maestri" root, with lowered limits.
# It proves the guard stops, in order, only what an agent started and only as
# much as it must, and that it leaves every protected process alone: claude
# sessions, databases, shells, editors, browsers, anything it cannot attribute.
# The attribution patterns are overridden so no real process can match.
# Needs ps, footprint and lsof, so it cannot run inside Claude Code's sandbox.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
guard=$root/bin/memory-guard
heavy=$root/bin/heavy

if ! ps -o pid= -p $$ >/dev/null 2>&1 || [ -z "$(ps -axo pid= 2>/dev/null | head -n 1)" ]; then
  echo "memory-guard: skipped, ps is not allowed here (run it outside Claude Code's sandbox)"
  exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/guard-test.XXXXXX")
T=$(cd "$T" && pwd -P) # lsof reports a process's cwd with symlinks resolved (/var is /private/var)
mkdir -p "$T/pids" "$T/bin" "$T/state" "$T/slot" "$T/proj/.maestri/floors/f1" "$T/elsewhere"
fail=0 total=0 guard_pid=""

# Every process this test starts writes its pid to $T/pids/<name> and carries $T
# in its command line. Clean-up stops exactly those, after checking that.
kill_mine() {
  local f p
  [ -n "$guard_pid" ] && kill -TERM "$guard_pid" 2>/dev/null
  for f in "$T"/pids/*; do
    [ -e "$f" ] || continue
    p=$(cat "$f")
    case $(ps -o command= -p "$p" 2>/dev/null) in *"$T"*) kill -KILL "$p" 2>/dev/null ;; esac
  done
  sleep 0.3
}
cleanup() {
  kill_mine
  rm -rf "$T"
}
trap cleanup EXIT

ok() { # ok <description> <condition command...>
  local d=$1
  shift
  total=$((total + 1))
  if ! "$@"; then
    echo "FAIL: $d"
    fail=$((fail + 1))
  fi
}
alive() { kill -0 "$(cat "$T/pids/$1")" 2>/dev/null; }
dead() { ! alive "$1"; }
wait_for() { # wait_for <seconds> <command...>
  local n=$(($1 * 5))
  shift
  while [ "$n" -gt 0 ]; do
    "$@" && return 0
    sleep 0.2
    n=$((n - 1))
  done
  return 1
}
nonempty() { [ -s "$1" ]; }
has_pid() { [ -s "$T/pids/$1" ]; }
contains() { grep -q -- "$2" "$1"; }
absent() { ! grep -q -- "$2" "$1"; }

# --- the stand-ins --------------------------------------------------------------------
# alloc <name> <argv0> <MB>: a process named argv0 that holds MB of memory
cat >"$T/bin/alloc" <<'EOF'
#!/bin/bash
# alloc <pids dir> <name> <argv0> <MB> <marker> [more args: words a command line may mention]
echo $$ >"$1/$2"
exec -a "$3" perl -e '$s = "x" x ($ARGV[0] * 1048576); sleep 900' "$4" "$5" "${@:6}"
EOF
# the agent: a stand-in for a claude session that starts the agent's processes
cat >"$T/bin/agent" <<EOF
#!/bin/bash
echo \$\$ >"$T/pids/agent"
A="$T/bin/alloc $T/pids"
HEAVY_DIR="$T/slot" HEAVY_NO_GATE=1 "$heavy" \$A job job 60 "$T" &
\$A vitest vitest 100 "$T" &
\$A headless chrome-headless-shell 70 "$T" &
\$A db postgres 50 "$T" &
\$A claude claude 40 "$T" vitest &
\$A browser "Google Chrome" 10 "$T" &
\$A editor vim 5 "$T" &
\$A shell bash 1 "$T" vitest &
wait
EOF
cat >"$T/bin/tree" <<EOF
#!/bin/bash
echo \$\$ >"$T/pids/root"
exec -a fake-claude /bin/bash "$T/bin/agent" &
wait
EOF
chmod +x "$T"/bin/*

start_tree() {
  (exec -a fake-maestri bash "$T/bin/tree" "$T") </dev/null >/dev/null 2>&1 &
  wait_for 10 has_pid claude && wait_for 10 has_pid job && wait_for 10 has_pid shell
  # a heavy-looking process nobody's agent started, and orphans
  "$T/bin/alloc" "$T/pids" outside vitest 50 "$T" </dev/null >/dev/null 2>&1 &
  (
    cd "$T/proj/.maestri/floors/f1" || exit
    "$T/bin/alloc" "$T/pids" orphan vitest 40 "$T" </dev/null >/dev/null 2>&1 &
  )
  (
    cd "$T/elsewhere" || exit
    "$T/bin/alloc" "$T/pids" orphan-elsewhere vitest 30 "$T" </dev/null >/dev/null 2>&1 &
  )
  wait_for 10 has_pid orphan-elsewhere
  sleep 2 # let the allocations land
}

# Limits lowered to this test's scale; patterns that only this test's processes match.
export TMPDIR=${TMPDIR:-/tmp}
export MG_STATE_DIR=$T/state MEMORY_GUARD_STATE=$T/state/gate HEAVY_DIR=$T/slot
export MG_RAM_MB=1000 MG_LIMIT_PCT=${LIMIT_PCT:-25} MG_HEADROOM_MB=40
export MG_SAMPLE_SECS=1 MG_FAST_SECS=1 MG_GRACE_SECS=1 MG_ORPHAN_GRACE_SECS=3 MG_PRECISE_PCT=0 MG_LEVEL_LOW=0
export MG_ROOT_RE='^fake-maestri( |$)' MG_AGENT_RE='^fake-claude( |$)' MG_DOCKER_RE='/no-such-docker/' MG_XPC_RE='^$'
export MG_TMP_RE='/no-such-tmp/' MG_FLOOR_RE="$T/proj/\\.maestri/floors/"
export MG_NOTIFY_CMD=$T/bin/notify
cat >"$T/bin/notify" <<EOF
#!/bin/bash
echo "\$1" >>"$T/notified"
EOF
chmod +x "$T/bin/notify"

mb() { # footprint of a process, MB, from footprint(1) itself
  footprint -p "$(cat "$T/pids/$1")" 2>/dev/null | awk '/Footprint:/ {for (i = 1; i <= NF; i++) if ($i == "Footprint:") {v = $(i + 1); u = $(i + 2)}; if (u == "KB") v /= 1024; if (u == "GB") v *= 1024; print int(v); exit}'
}

# =================================================================================================
echo "== dry run: what it would stop, and what it keeps"
start_tree
ok "the stand-ins hold the memory they were given" [ "$(mb vitest)" -ge 100 ]
"$guard" --dry-run >"$T/dry.out" 2>&1
sed -n '1,/^kept, never stopped/p' "$T/dry.out" >"$T/dry.stop"
sed 's/^/  | /' "$T/dry.out" | head -30
ok "the dry run says it is over the limit" contains "$T/dry.out" 'over the limit: yes'
ok "it would stop the heavy job's group first" contains "$T/dry.stop" "group $(sed -n 's/^pgid=//p' "$T/slot/holder")"
ok "it may stop the agent's vitest" contains "$T/dry.stop" "pid $(cat "$T/pids/vitest")  "
ok "it may stop the agent's headless browser" contains "$T/dry.stop" "pid $(cat "$T/pids/headless")  "
ok "it may stop the orphan in the floor" contains "$T/dry.stop" "pid $(cat "$T/pids/orphan") "
for name in claude db shell editor browser agent root outside orphan-elsewhere; do
  ok "the dry run does not select $name" absent "$T/dry.stop" "pid $(cat "$T/pids/$name") "
done
for name in claude db shell editor browser agent root vitest headless orphan job outside orphan-elsewhere; do
  ok "the dry run stopped nothing ($name)" alive "$name"
done

# =================================================================================================
echo "== over the limit: in order, and only as much as needed"
"$guard" run >"$T/guard.out" 2>&1 &
guard_pid=$!
ok "the job's group is stopped" wait_for 20 dead job
ok "the agent's vitest is stopped" wait_for 20 dead vitest
ok "the orphan in the floor is reaped after its grace period" wait_for 20 dead orphan
sleep 3
ok "the headless browser is kept: enough was freed" alive headless
for name in claude db shell editor browser agent root outside orphan-elsewhere; do
  ok "$name was never touched" alive "$name"
done
log=$T/state/log
ok "the job's group went before the vitest" bash -c "grep -n 'stop group\|stop pid' '$log' | head -n 1 | grep -q 'stop group'"
ok "the log says why" contains "$log" 'of 250 MB'
ok "the heavy job's slot is free again" lockf -k -t 0 "$T/slot/slot.lock" true
ok "the gate file has the limit and the total" bash -c "grep -q '^limit_mb=250' '$T/state/gate' && grep -q '^total_mb=' '$T/state/gate'"
"$guard" status >"$T/status.out" 2>&1
sed 's/^/  | /' "$T/status.out" | head -14
ok "status shows the limit" contains "$T/status.out" 'limit 25% = 250 MB'
ok "status shows totals per group" contains "$T/status.out" 'maestri '
ok "status shows the slot" contains "$T/status.out" 'slot     free'
ok "status shows recent actions" contains "$T/status.out" 'stop'
kill_mine
guard_pid=""
rm -rf "$T/state"/* "$T"/pids/* "$T/notified"

# =================================================================================================
echo "== under the limit it stops nothing, but still reaps orphans"
LIMIT_PCT=90 start_tree
MG_LIMIT_PCT=90 "$guard" run >"$T/guard.out" 2>&1 &
guard_pid=$!
ok "an orphan in a floor is reaped after its grace period" wait_for 20 dead orphan
for name in claude db shell editor browser agent root vitest headless job outside orphan-elsewhere; do
  ok "$name is untouched under the limit" alive "$name"
done
kill_mine
guard_pid=""
rm -rf "$T/state"/* "$T"/pids/* "$T/notified"

# =================================================================================================
echo "== over the limit with nothing it may stop: it tells the owner, once"
MG_LIMIT_PCT=5 start_tree
MG_LIMIT_PCT=5 "$guard" run >"$T/guard.out" 2>&1 &
guard_pid=$!
ok "everything it may stop goes" wait_for 25 dead headless
sleep 6
for name in claude db shell editor browser agent root outside orphan-elsewhere; do
  ok "$name survives even then" alive "$name"
done
ok "it notified the owner" wait_for 10 nonempty "$T/notified"
ok "once, not every sample" [ "$(wc -l <"$T/notified")" -eq 1 ]
ok "the notice says what uses the memory" contains "$T/notified" 'MB'
kill_mine
guard_pid=""
rm -rf "$T/state"/* "$T"/pids/* "$T/notified"

# =================================================================================================
echo "== a heavy job whose shell has ended is not an orphan: the slot owns it"
(
  cd "$T/proj/.maestri/floors/f1" || exit
  HEAVY_NO_GATE=1 "$heavy" "$T/bin/alloc" "$T/pids" liveheavy vitest 30 "$T" </dev/null >/dev/null 2>&1 &
  "$T/bin/alloc" "$T/pids" strayorphan vitest 30 "$T" </dev/null >/dev/null 2>&1 &
)
wait_for 10 has_pid liveheavy
wait_for 10 has_pid strayorphan
MG_LIMIT_PCT=90 "$guard" run >"$T/guard.out" 2>&1 &
guard_pid=$!
ok "an orphan beside it is reaped (the control)" wait_for 20 dead strayorphan
sleep 3
ok "the live heavy job is left to its lease" alive liveheavy
ok "and the guard logged no stop for it" absent "$T/state/log" "$(cat "$T/pids/liveheavy")"
kill_mine
guard_pid=""
rm -rf "$T/state"/* "$T"/pids/* "$T/notified" "$T/slot"/*

# =================================================================================================
echo "== a forged slot record cannot point the guard at another process group"
set -m # the tree gets a process group of its own: the one the record will name
start_tree
set +m
"$T/bin/alloc" "$T/pids" forger vitest 1 "$T" </dev/null >/dev/null 2>&1 &
wait_for 5 has_pid forger
printf 'lockf=%s\ninner=%s\nstart=%s\nlease=1200\ncwd=/\ncmd=forged\npgid=%s\n' "$(cat "$T/pids/forger")" "$(cat "$T/pids/forger")" "$(date +%s)" "$(cat "$T/pids/root")" >"$T/slot/holder"
"$guard" run >"$T/guard.out" 2>&1 &
guard_pid=$!
ok "it is over the limit and stops what it may" wait_for 20 dead vitest
sleep 2
ok "it refused the forged group, and said so" contains "$T/state/log" 'keep heavy job group'
for name in claude db shell editor browser agent root; do
  ok "$name, in the named group, was not touched" alive "$name"
done
kill_mine
guard_pid=""
rm -rf "$T/state"/* "$T"/pids/* "$T/notified" "$T/slot"/*

# =================================================================================================
echo "== identity: a pid whose start time is not the one selected is left alone"
export MG_SOURCE_ONLY=1
# shellcheck source=/dev/null
. "$guard"
unset MG_SOURCE_ONLY
"$T/bin/alloc" "$T/pids" identity vitest 1 "$T" </dev/null >/dev/null 2>&1 &
wait_for 5 has_pid identity
printf 'pid %s Mon_Jan_1_00:00:00_2001 agent vitest\n' "$(cat "$T/pids/identity")" | stop_items
ok "a stale start time means no signal" alive identity
ok "and the log says it skipped" contains "$T/state/log" "skip pid $(cat "$T/pids/identity")"
printf 'pid %s %s agent vitest\n' "$(cat "$T/pids/identity")" "$(lst "$(cat "$T/pids/identity")")" | stop_items
ok "the right start time is stopped" wait_for 6 dead identity

echo "memory-guard: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
