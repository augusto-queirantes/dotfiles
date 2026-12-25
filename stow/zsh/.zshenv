# Read by every zsh (login, interactive, scripts) — keep it tiny.

# `brew bundle` / `brew bundle cleanup` work from any directory.
export HOMEBREW_BUNDLE_FILE="$HOME/Personal/dotfiles/Brewfile"

# Stop Apple Terminal's session save/restore churn (~/.zsh_sessions).
export SHELL_SESSIONS_DISABLE=1

# just-a-cli shell init, cached by binary mtime (a live eval costs ~65ms on
# every shell, including scripts). No-op on machines without it.
_just_bin="$HOME/Projects/just-a-cli/bin/just"
_just_cache="$HOME/.cache/zsh/just-init.zsh"
if [[ -x "$_just_bin" ]]; then
  if [[ ! -s "$_just_cache" || "$_just_bin" -nt "$_just_cache" ]]; then
    mkdir -p "${_just_cache:h}"
    "$_just_bin" init it >| "$_just_cache" 2>/dev/null
  fi
  source "$_just_cache"
fi
unset _just_bin _just_cache

# Maestri terminals export $MAESTRI_CLI without putting its folder on PATH,
# and agents (and Maestri's own skills) call plain `maestri`.
[[ -n "${MAESTRI_CLI-}" ]] && path=("${MAESTRI_CLI:h}" $path)

# Rex keeps its CLI inside the app bundle and links nothing onto PATH. Agents,
# Rex's skill and its Claude Code SessionStart hook all call plain `rex`.
_rex_bin="/Applications/Rex Beta.app/Contents/Helpers/Rex Server.rex/Contents/MacOS"
[[ -x "$_rex_bin/rex" ]] && path=("$_rex_bin" $path)
unset _rex_bin

# Linha AI's agents, on Ground or on a Maestri floor, don't load the claude.ai
# connectors (mail, calendar, Slack...): those are signed in to another
# account. Only the process env works; a project's settings.json env doesn't.
case $PWD in
  "$HOME"/Personal/linha-* | "$HOME"/Personal/.maestri/floors/linha-*)
    export ENABLE_CLAUDEAI_MCP_SERVERS=false
    ;;
esac

# agent-browser starts Chrome through bin/agent-chrome, which refuses a browser
# the memory limit has no room for.
[[ -x $HOME/.local/bin/agent-chrome ]] && export AGENT_BROWSER_EXECUTABLE_PATH=$HOME/.local/bin/agent-chrome

# Machine-local env — API keys, tokens. Untracked; never put secrets in this
# repo (it is public).
[[ -f "$HOME/.zshenv.local" ]] && source "$HOME/.zshenv.local"
