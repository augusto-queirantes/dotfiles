#!/usr/bin/env bash
# Table test for bin/claude-guard: commands it must refuse and must let pass,
# the false positives included, and the memory gate on commands that add load.
# Runs the real hook with real hook input; the gate reads fake state files.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
guard=$root/bin/claude-guard
tmp=$(mktemp -d "${TMPDIR:-/tmp}/guard-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fail=0 total=0

hook() { # hook <command> [agent] [agent id, for a subagent]: prints stderr, returns the hook's exit code
  jq -n --arg c "$1" --arg a "${2:-}" --arg id "${3:-}" '{tool_input: {command: $c}, agent_type: $a} + if $id == "" then {} else {agent_id: $id} end' | { "$guard" >/dev/null; } 2>&1
}

expect() { # expect <refuse|pass> <command> [expected stderr fragment]
  local want=$1 cmd=$2 frag=${3:-} out rc
  total=$((total + 1))
  out=$(hook "$cmd")
  rc=$?
  if { [ "$want" = refuse ] && [ "$rc" -ne 2 ]; } || { [ "$want" = pass ] && [ "$rc" -ne 0 ]; }; then
    echo "FAIL: expected $want (got exit $rc): $cmd"
    [ -n "$out" ] && echo "      $out"
    fail=$((fail + 1))
  elif [ -n "$frag" ] && [[ $out != *"$frag"* ]]; then
    echo "FAIL: message for '$cmd' lacks '$frag': $out"
    fail=$((fail + 1))
  fi
}

# No state file: the gate is open, so only the matching is under test here.
export MEMORY_GUARD_STATE=$tmp/none

# --- heavy work that must go through heavy ------------------------------------
# shellcheck disable=SC2016
refuse_heavy=(
  'next dev' 'next build' 'next start' 'npx next dev' 'bunx next build' 'next'
  'vite' 'vite build' 'npx vite preview' 'webpack --mode production' 'webpack-dev-server'
  'bun run dev' 'bun dev' 'bun run build' 'bun test' 'bun run test' 'bun run test:unit' 'bun run typecheck'
  'npm run dev' 'npm run build' 'npm test' 'npm start' 'npm run start' 'npm run type-check'
  'pnpm dev' 'pnpm build' 'pnpm test' 'pnpm run typecheck' 'pnpm --filter web dev' 'pnpm -r build'
  'yarn dev' 'yarn build' 'yarn test' 'yarn workspace web build' 'yarn run start'
  'tsc' 'tsc --noEmit' 'npx tsc -p .' 'bunx tsc --noEmit' 'bun x vitest' 'pnpm exec vitest run' 'npm exec -- jest'
  'jest' 'jest --watch' 'vitest' 'vitest run' 'npx vitest' 'playwright test' 'npx playwright test --headed' 'cypress run'
  'rspec' 'bundle exec rspec spec/models' 'bundle exec rails server' 'rails server' 'rails s' 'bin/rails s' 'bin/rails test' 'rake spec' 'bin/dev'
  'pytest' 'python -m pytest tests' 'python3 manage.py runserver' 'cargo test' 'cargo build --release' 'go test ./...' 'go build ./cmd/x'
  './gradlew build' 'mvn test' 'astro dev' 'nuxt build' 'ng serve' 'expo start' 'turbo run build' 'nx test' 'foreman start'
  'chrome-headless-shell --dump-dom https://example.com'
  'PORT=3001 bun run dev' 'NODE_ENV=test bun test' 'cd web && bun run dev' 'cd web; npm run build' 'git pull && bun run build'
  'bun run build 2>&1 | tail -20' 'bun test > out.log 2>&1' 'bun run dev &' 'time bun run build' 'nohup bun run dev &'
  'timeout 60 bun test' 'env CI=1 bun test' 'mise exec node@22 -- npm run build'
  'bash -c "bun run build"' "sh -c 'cd web && npm run dev'" 'zsh -lc "next build"' 'eval "bun test"'
  'echo start; bun run build' 'if true; then bun run build; fi' '(cd web && bun run dev)' 'echo $(bun run build)'
  'bun run --filter web build' 'npm run build:prod' 'bun run dev:web'
)
for c in "${refuse_heavy[@]}"; do expect refuse "$c" 'heavy'; done

# The refusal says exactly what to run instead.
expect refuse 'bun run dev' 'Run it through the one machine-wide slot instead: heavy bun run dev'
expect refuse 'cd web && npm run build 2>&1 | tail' 'heavy npm run build 2>'
expect refuse 'PORT=3001 bun run dev' 'heavy env PORT=3001 bun run dev'
expect refuse 'echo ok && next build && echo done' 'heavy next build'

# --- what must pass --------------------------------------------------------------
pass=(
  'heavy bun run dev' 'heavy next build' 'heavy bun test' 'heavy npm run build &' 'cd web && heavy bun run dev' 'bin/heavy bun test'
  'heavy "bun run build"' "heavy 'cd web && next build'" 'heavy --status' 'PORT=3001 heavy env bun run dev'
  'bun install' 'bun add vitest' 'bun add -d typescript tsc' 'npm install' 'npm ci' 'npm install vitest' 'npm install --save-dev vite' 'npm uninstall jest'
  'pnpm install' 'pnpm add -D playwright' 'pnpm add webpack' 'yarn' 'yarn add vite' 'yarn install' 'yarn why webpack'
  'npm view vite version' 'npm run lint' 'bun run lint' 'bun run format' 'pnpm lint' 'npx prettier --write src/a.ts' 'bunx oxlint src/a.ts'
  'npx playwright install' 'npx playwright install chromium' 'playwright install' 'tsc --version' 'vitest --help' 'vite --version' 'next --version' 'jest --version'
  'git commit -m "fix build"' 'git commit -m "bun run dev is slow"' "git commit -m 'next build fails; tsc too'" 'git log --grep="vite build"'
  'grep -rn "next build" .' 'rg "bun run dev" docs' 'echo bun run dev' 'echo "next dev && bun test"' 'cat vitest.config.ts' 'ls node_modules/.bin/jest'
  'man tsc' 'which vite' 'rm -rf .next dist' 'mkdir build' 'cd build' 'ls build' 'cat package.json | jq .scripts.build' 'touch next.config.js'
  'gh pr create --title "build: bump next" --body "run bun test"' 'git switch -c feat/dev-server' 'git checkout test' 'git diff main -- dev'
  'bash scripts/lint.sh' "bash -c 'echo hi'" 'sh -c "ls build"' 'eval "echo bun test"'
  'echo ok # bun run build' '# bun run dev' 'curl -s localhost:3000/build'
  'cat > run.sh <<EOF
bun run build
next dev
EOF' "cat <<'EOF' > notes.md
vitest run
npm run dev
EOF
echo done" "git commit -m \"fix: line one
bun run build
line three\""
  'bun run lint src/dev.ts' 'npm run lint -- --fix dev' 'docker-compose down' 'docker ps' 'docker compose ps' 'docker compose down' 'docker logs db' 'docker exec db psql -c "select 1"' 'docker compose logs run' 'docker images'
  'maestri list' 'maestri ask "Cto" "run bun test"' 'maestri floor status "working"' 'maestri notify "done"'
  'gh pr view 1' 'git status' 'ls -la' 'bundle install' 'bundle exec rubocop app/models/a.rb' 'go fmt ./...' 'cargo fmt' 'mix deps.get' 'python3 script.py' 'python -m venv .venv'
)
for c in "${pass[@]}"; do expect pass "$c"; done

# --- existing behaviour, unchanged ------------------------------------------------
expect refuse 'git push --force origin x' 'force pushes'
expect refuse 'git -C /tmp/x push -f origin x' 'force pushes'
expect refuse 'git push origin +main' 'force pushes'
expect refuse 'gh pr merge 5' 'only the CTO session merges'
expect refuse 'gh api repos/o/r/pulls/5/merge -X PUT' 'only the CTO session merges'
expect pass 'git push -u origin feat/x'
total=$((total + 1))
out=$(hook 'gh pr merge 5' cto)
rc=$?
[ "$rc" -eq 0 ] || {
  echo "FAIL: the CTO session must merge: $out"
  fail=$((fail + 1))
}
for agent in cto:cto general-purpose CTO cto2 'cto a1'; do
  read -r name id <<<"$agent"
  total=$((total + 1))
  out=$(hook 'gh pr merge 5' "$name" "$id")
  rc=$?
  [[ $rc -eq 2 && $out == *'only the CTO session merges'* ]] || {
    echo "FAIL: agent \"$agent\" must not merge: rc=$rc $out"
    fail=$((fail + 1))
  }
done
for c in 'gh pr merge 5 --admin' 'gh pr merge 5 --admin=true' 'gh pr merge 5 "--admin"' 'gh pr merge --admin; ls'; do
  total=$((total + 1))
  out=$(hook "$c" cto)
  rc=$?
  [[ $rc -eq 2 && $out == *'--admin merges past'* ]] || {
    echo "FAIL: must be refused for the CTO: $c: rc=$rc $out"
    fail=$((fail + 1))
  }
done
# A project's own cto agent replaces the user-level one; the user's own folder is no project.
mkdir -p "$tmp/proj/.claude/agents" "$tmp/proj/web"
printf -- '---\nname: "cto"\n---\n' >"$tmp/proj/.claude/agents/boss.md"
total=$((total + 2))
out=$(CLAUDE_PROJECT_DIR=$tmp/proj/web hook 'gh pr merge 5' cto)
[[ $? -eq 2 && $out == *'defines its own cto agent'* ]] || {
  echo "FAIL: a project with its own cto agent must not merge: $out"
  fail=$((fail + 1))
}
out=$(CLAUDE_CONFIG_DIR=$tmp/proj/.claude CLAUDE_PROJECT_DIR=$tmp/proj/web hook 'gh pr merge 5' cto) || {
  echo "FAIL: the user-level cto agent must merge: $out"
  fail=$((fail + 1))
}

# --- the memory gate on commands that add load --------------------------------------
now=$(date +%s)
state() { # state <total_mb> <epoch> [level_gate]
  printf 'epoch=%s\ntotal_mb=%s\nlimit_mb=11000\ngate_mb=9000\nlevel_gate=%s\n' "$2" "$1" "${3:-0}" >"$tmp/state"
}
load=(
  'heavy bun run build' 'docker compose up -d db' 'docker-compose up' 'docker run --rm postgres:16' 'docker start db' 'docker container run alpine'
  'agent-browser open https://example.com' 'agent-browser --session qa open https://example.com' 'agent-browser --session=qa --headed goto example.com' 'npx agent-browser open https://example.com' 'cd web && agent-browser --profile /tmp/p --session qa open localhost:3000' 'agent-browser batch "open" "snapshot"' 'agent-browser --json a11y https://example.com'
  'docker compose -f docker-compose.test.yml up --build' 'docker compose run --rm test' 'maestri recruit "x" --preset "Claude Code"' 'maestri floor create "t" --branch b' 'maestri floor load "t"'
)
export MEMORY_GUARD_STATE=$tmp/state
state 5000 "$now"
for c in "${load[@]}"; do expect pass "$c"; done
state 9500 "$now"
for c in "${load[@]}"; do expect refuse "$c" 'start gate'; done
state 9500 "$((now - 600))" # a state the guard stopped writing is not trusted for the total
for c in "${load[@]}"; do expect pass "$c"; done
if [ -n "$(sysctl -n kern.memorystatus_level 2>/dev/null)" ]; then
  state 5000 "$now" 101 # system memory below the gate
  for c in "${load[@]}"; do expect refuse "$c" 'memory available'; done
else
  echo "skipped: the system memory level gate (sysctl kern.memorystatus_level is unreadable here)"
fi
state 9500 "$now"
for c in 'agent-browser close' 'agent-browser --session qa close --all' 'agent-browser snapshot -i' 'agent-browser --session qa get text body' 'agent-browser --session qa click @e1' 'agent-browser screenshot /tmp/a.png' 'agent-browser session list' 'agent-browser --help' 'agent-browser skills get core' 'git commit -m "agent-browser open is gated"' 'echo agent-browser open'; do expect pass "$c"; done
for c in 'docker ps' 'maestri list' 'bun install' 'git status' 'docker compose down' 'maestri floor status "x"'; do expect pass "$c"; done
expect refuse 'bun run build' 'heavy bun run build' # not through heavy: refused whatever the load

echo "claude-guard: $((total - fail))/$total passed"
[ "$fail" -eq 0 ]
