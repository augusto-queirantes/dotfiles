#!/usr/bin/env bash
# Runs every test file in this folder; fails if one fails.
set -u
cd "$(dirname "$0")" || exit 1
status=0
for t in agent-chrome.sh claude-guard.sh heavy.sh install.sh memory-guard.sh; do
  echo "=== $t"
  bash "$t" || status=1
done
exit "$status"
