#!/usr/bin/env bash
# Tests for install/memory-guard.sh: the plist it writes is valid, running it
# again changes nothing, and uninstall removes it. launchd itself is not touched.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fail=0 total=0
ok() {
  local d=$1
  shift
  total=$((total + 1))
  "$@" || {
    echo "FAIL: $d"
    fail=$((fail + 1))
  }
}

mkdir -p "$tmp/home/.local/bin" "$tmp/agents"
ln -s "$root/bin/memory-guard" "$tmp/home/.local/bin/memory-guard"
export HOME=$tmp/home MG_AGENTS_DIR=$tmp/agents MG_NO_LOAD=1
plist=$tmp/agents/tech.augusto.memory-guard.plist

bash "$root/install/memory-guard.sh" install >/dev/null
ok "it writes the plist" [ -s "$plist" ]
ok "the plist is valid" plutil -lint "$plist"
ok "it runs the linked script" grep -q "$tmp/home/.local/bin/memory-guard" "$plist"
ok "it keeps it alive from login" bash -c "plutil -extract KeepAlive raw '$plist' | grep -q true && plutil -extract RunAtLoad raw '$plist' | grep -q true"
cp "$plist" "$tmp/first.plist"
bash "$root/install/memory-guard.sh" install >/dev/null
ok "installing again changes nothing" cmp -s "$plist" "$tmp/first.plist"
bash "$root/install/memory-guard.sh" uninstall >/dev/null
ok "uninstall removes the plist" [ ! -e "$plist" ]
bash "$root/install/memory-guard.sh" uninstall >/dev/null
ok "uninstalling twice is fine" [ $? -eq 0 ]
rm "$tmp/home/.local/bin/memory-guard"
bash "$root/install/memory-guard.sh" install >/dev/null 2>&1
ok "it refuses without the linked script" [ $? -ne 0 ]

echo "install: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
