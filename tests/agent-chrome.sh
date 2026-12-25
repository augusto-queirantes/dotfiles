#!/usr/bin/env bash
# Tests for bin/agent-chrome and `heavy --reserve-browser`: browsers started
# together share the room under the start gate. No real browser runs: the
# "Chrome" is a script in this test's folder that sleeps, and the guard's state
# is a file the test writes.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agent-chrome-test.XXXXXX")
started=""
end_browsers() { # only pids this test started
  local p
  for p in $started; do kill -KILL "$p" 2>/dev/null; done
  # shellcheck disable=SC2086
  wait $started 2>/dev/null
  started=""
}
cleanup() {
  end_browsers
  rm -rf "$tmp"
}
trap cleanup EXIT
fail=0 total=0
ok() { # ok <description> <condition command...>
  local d=$1
  shift
  total=$((total + 1))
  "$@" || {
    echo "FAIL: $d"
    fail=$((fail + 1))
  }
}

export HEAVY_DIR=$tmp/slot MEMORY_GUARD_STATE=$tmp/state AGENT_CHROME_BIN=$tmp/chrome
unset HEAVY_HOLDER HEAVY_NO_GATE
cat >"$tmp/chrome" <<'STUB'
#!/bin/bash
echo "$*" >"${0%/*}/run.$$"
[ "${1:-}" = --version ] || exec sleep 60
STUB
chmod +x "$tmp/chrome"

state() { # state <total_mb> [age of the sample in seconds]
  printf 'epoch=%s\ntotal_mb=%s\nlimit_mb=11468\ngate_mb=9420\nlevel_gate=0\n' "$(($(date +%s) - ${2:-0}))" "$1" >"$tmp/state"
}
launch() { # launch <n>: n browsers at the same moment, as a script starts them
  local i
  for i in $(seq "$1"); do
    "$root/bin/agent-chrome" --headless "--tab=$i" 2>>"$tmp/err" &
    started="$started $!"
  done
}
running() { # waits until each launch became the stub or was refused, then counts the stubs
  local p n=0 i
  for p in $started; do
    for i in $(seq 100); do
      [ -e "$tmp/run.$p" ] && n=$((n + 1)) && break
      kill -0 "$p" 2>/dev/null || break
      sleep 0.1
    done
  done
  echo "$n"
}
reset() {
  end_browsers
  rm -rf "$tmp/slot" "$tmp"/run.* "$tmp/err"
}

state 5000
launch 6
ok "six at once: as many start as fit under the gate, four" [ "$(running)" -eq 4 ]
ok "a refusal says why" grep -q 'browsers just started will take up to 4800 MB more' "$tmp/err"
ok "a job does not start on top of them either" bash -c "! '$root/bin/heavy' true 2>/dev/null"
ok "the hook's check does not count an open browser twice" "$root/bin/heavy" --check
end_browsers
launch 1
ok "browsers that ended free their room" [ "$(running)" -eq 1 ]

reset
state 9400
launch 6
ok "just under the gate one starts" [ "$(running)" -eq 1 ]

reset
state 9500
launch 1
ok "over the gate none starts" [ "$(running)" -eq 0 ]

reset
state 7000
"$root/bin/heavy" sleep 20 &
server=$!
launch 1
ok "a dev server and one browser run together" [ "$(running)" -eq 1 ]
kill -TERM "$server"
wait "$server" 2>/dev/null

reset
state 8500 50
launch 1
ok "the first of two starts" [ "$(running)" -eq 1 ]
first=${started# }
launch 1
ok "a sample from before the first does not let the second in" [ "$(running)" -eq 1 ]
echo "$(($(date +%s) - 70)) $first" >"$tmp/slot/browsers"
state 8500
launch 1
ok "a sample a minute after the first does" [ "$(running)" -eq 2 ]

reset
state 9500
ok "asking for the version is no browser" "$root/bin/agent-chrome" --version

echo "agent-chrome: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
