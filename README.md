# dotfiles

[![ci](https://github.com/augusto-queirantes/dotfiles/actions/workflows/ci.yml/badge.svg)](https://github.com/augusto-queirantes/dotfiles/actions/workflows/ci.yml)

Personal macOS dev environment. One command on a fresh machine, everything is set up.

## Quick start

```bash
git clone git@github.com:augusto-queirantes/dotfiles.git ~/Personal/dotfiles
cd ~/Personal/dotfiles
make setup
```

Reopen the terminal afterwards. Inside `tmux`, press `prefix + I` (Ctrl-a, then `I`) to install tmux plugins. Open `nvim` once — lazy.nvim auto-installs plugins.

## What `make setup` does

1. Installs Xcode Command Line Tools (if missing).
2. Installs Homebrew (if missing).
3. `brew bundle` — installs every CLI/cask/font in `Brewfile`.
4. `stow` — symlinks every `stow/<pkg>/` into `$HOME`.
5. Symlinks `bin/*` into `~/.local/bin`.
6. Applies macOS defaults (`install/macos.sh`).
7. Post-install: TPM, mise runtimes, atuin history import, git maintenance, default shell.

## Make targets

| Target       | Purpose |
|--------------|---------|
| `setup`      | Full bootstrap — what you run on a fresh Mac. |
| `brew`       | Run `brew bundle`. |
| `stow`       | Symlink every package into `$HOME`. |
| `restow`     | Re-link after adding/renaming files. |
| `unstow`     | Remove all symlinks. |
| `bin`        | Symlink `bin/*` into `~/.local/bin`. |
| `guard`      | Install and load the memory-guard launchd agent (idempotent). |
| `unguard`    | Unload and remove it. |
| `test`       | Run the tests for `heavy`, `claude-guard`, `memory-guard` and its installer. |
| `macos`      | Apply macOS defaults. |
| `post`       | Re-run post-install steps. |
| `check`      | Stow dry-run + `brew bundle check` + shell-startup benchmark. |
| `lint`       | shellcheck + shfmt over every script. |
| `brew-drift` | List packages installed but not declared in the Brewfile. |

CI runs `lint` and a stow smoke test on every push, plus a full
`brew bundle` install on a macOS runner weekly — Brewfile rot and
macOS-update breakage surface there before they hit a fresh machine.

## How config sync works

Configs live under `stow/<package>/` and are **symlinked** into `$HOME`. That means:

- Edit a file in this repo → the running tool sees the change immediately.
- Edit a file under `~/.config/...` directly → you edited the file in this repo (it's a symlink).
- After committing repo changes, no sync step is needed — symlinks already point here.

If you add a new file or rename one inside a stow package, run `make restow`.

## Layout

```
dotfiles/
├── Makefile              # `make setup` entrypoint
├── Brewfile              # all brew/cask/font packages
├── .github/workflows/    # CI: lint + stow smoke + weekly full install
├── install/
│   ├── bootstrap.sh      # xcode + brew + brew bundle
│   ├── macos.sh          # macOS defaults
│   ├── memory-guard.sh   # install/uninstall the memory-guard launchd agent
│   └── post.sh           # TPM, mise, Docker memory cap, atuin import, gh scope, git maintenance, shell
├── tests/                # claude-guard table, heavy, memory-guard, installer (make test)
├── docs/                 # per-tool cheatsheets (tmux, nvim, …)
├── stow/                 # each subdir is a stow package
│   ├── zsh/.zshrc + .zshenv + .zprofile
│   ├── rex/.config/rex/init.lua
│   ├── tmux/.config/tmux/tmux.conf
│   ├── nvim/.config/nvim/...
│   ├── git/.gitconfig + .gitignore_global
│   ├── mise/.config/mise/config.toml
│   └── claude/.claude/    # Claude Code: settings, CLAUDE.md, the cto agent, output style
├── maestri/roles/        # Maestri role prompts: project-cto, tech-support, cmo
└── bin/                  # personal scripts → ~/.local/bin
    ├── claude-guard      # Claude Code PreToolUse hook: no force pushes; only the CTO merges; heavy work through `heavy`
    ├── heavy             # the one machine-wide slot for heavy work
    ├── memory-guard      # launchd agent: keeps Maestri and what it runs under 70% of RAM
    ├── git-protect-main  # global pre-push hook: no pushes to main/master
    ├── maestri-presets   # Maestri presets and roles; run from a Maestro terminal
    └── tmux-sessionizer
```

## Maestri workspaces

`bin/maestri-presets` applies the Maestri presets and the three global roles in
`maestri/roles/` (Project CTO, Tech Support, CMO). Run it from a Maestro
terminal; a role that terminals are using is skipped, with a line saying so,
until you rerun it with `--restart` (writing a role restarts its terminals and
loses their chat). It also removes the earlier CTO, Engineer and QA roles and
the Developer and QA presets once nothing uses them.

A workspace is a Project CTO on Ground plus any other role it needs (Tech
Support, CMO). The CTO runs as the agent in
`stow/claude/.claude/agents/cto.md` (`make stow` links it), and only its session
may merge a pull request. It picks the agents and skills itself: code changes get a
floor with a plain Claude, other work gets subagents or a Claude beside it on
Ground, and chores that come back become Maestri routines.

## Memory limit for agents

Every Maestri floor used to start its own database, dev server, build and
browser, and together they filled the Mac. Four pieces keep Maestri and
everything it runs (its terminals, dev servers, builds, tests, browsers,
Docker) at or under 70% of RAM, enforced by the machine:

- `bin/heavy <command>` is the one slot for heavy work across every workspace:
  a kernel lock (`lockf`) in `/private/tmp/claude`, which a sandboxed command
  and an unsandboxed one both reach. It waits a bounded time, names the holder
  when it gives up, runs the command in its own process group, passes output,
  exit code and Ctrl-C through, takes the whole group down with it, and ends
  the job after a lease (20 minutes). To check an app: `heavy bun run dev &`,
  test with a browser, stop it. `heavy --status` names the holder.
- `bin/claude-guard` (the PreToolUse hook every session already runs) refuses
  heavy commands not run through `heavy`, and, near the limit, anything that
  adds load: heavy jobs, `docker compose up`, `docker run`, `docker start`,
  `maestri recruit`, `maestri floor create|load`, `agent-browser open` (and
  `batch`, `a11y`, `vitals`, which launch a browser). `close`, `get`, `snapshot`
  and the rest always pass.
- `bin/agent-chrome` is the Chrome `agent-browser` launches (`.zshenv` sets
  `AGENT_BROWSER_EXECUTABLE_PATH`), so every browser is checked as it starts,
  also from a loop or a script, which the hook cannot see. Each one allowed
  counts as 1200 MB until the guard has sampled it a minute after its start, so
  browsers started together cannot all pass on the same reading. It does not see
  browsers started another way: `--executable-path`, Playwright, Lighthouse.
- `bin/memory-guard` is a launchd agent (`make guard`) that measures footprints
  (compressed memory included) of Maestri's tree, Docker, Maestri's WebKit
  pages, what agents left orphaned in floors and the browsers QA drives (an
  `agent-browser` daemon and everything under it, found by descent from the
  daemon, so your own Chrome windows are never counted), and above the limit
  stops the current `heavy` job, then other agent dev servers, builds, test
  runners and headless browsers (a daemon and its browser as one unit).
  It never touches claude sessions, Maestri, Docker,
  databases, shells, editors, your own browser or anything it cannot attribute
  to an agent. `memory-guard status` shows totals, the slot and recent actions;
  `memory-guard --dry-run` shows what it would stop. The limits are named
  constants at the top of the file.

## Stack

- **Shell:** zsh (bare, tuned for <70ms startup: static brew env, cached
  compinit, cached tool inits) + native vcs_info prompt + zsh-autosuggestions +
  zsh-syntax-highlighting + fzf + fzf-tab + zoxide + atuin (Ctrl-R history)
- **Terminal:** Rex by Superlogical (preview build, installed by
  `install/bootstrap.sh` from its update feed, then self-updating). Key
  bindings in `stow/rex/.config/rex/init.lua`; theme and font are app settings,
  applied by `install/macos.sh`
- **Multiplexer:** tmux + TPM (`tmux-sensible`, `resurrect`, `continuum`);
  `Ctrl-a` prefix; `prefix + f` opens [sesh](https://github.com/joshmedeski/sesh)
  (zoxide-aware session picker), `prefix + F` the classic sessionizer
- **Editor:** Neovim + lazy.nvim — blink.cmp completion, conform.nvim
  format-on-save, nvim-lint, telescope (+ fzf-native, ui-select), treesitter
  (main branch + textobjects), LSP for Rails, TypeScript/React, Go, Lua and
  the JSON/CSS/HTML trio (Ruby via mise, the rest via Mason), neo-tree, flash.nvim, nvim-surround, mini.ai, trouble.nvim, gitsigns,
  lualine, vim-tmux-navigator. Plugin versions pinned in `lazy-lock.json`.
  See [`docs/nvim.md`](docs/nvim.md).
- **Runtimes:** mise (configure in `stow/mise/.config/mise/config.toml`)
- **CLI:** ripgrep, fd, bat, eza, delta, difftastic, jq, yq, gh, lazygit,
  git-absorb, jj, btop, yazi (`y` cd-on-quit wrapper), dust, duf, sd,
  hyperfine, xh, glow, tree
- **Other:** Raycast, JetBrainsMono Nerd Font
- **AI assistant:** Claude Code with global `CLAUDE.md`, a default output
  style, statusline, and language server plugins (Ruby, TypeScript/JS).

## Claude Code setup

The `claude` stow package symlinks settings into `~/.claude/`:

| Path | What it is |
|------|-----------|
| `settings.json` | Global settings — model, output style, permissions, sandbox, statusline |
| `CLAUDE.md` | Personal instructions injected into every session |
| `output-styles/simpler-answers.md` | "Simpler Answers" output style, set as default via `outputStyle` — terse, action-first answers |
| `statusline.sh` | Status line: model \| dir (branch) \| context % \| session cost |

No global hooks. Code formatting belongs to each project's pre-commit/CI.

Per-machine overrides go in `~/.claude/settings.local.json` (untracked).

Auto-memory is on by default (Claude Code ≥ 2.1.59): per-project notes live in
`~/.claude/projects/<project>/memory/MEMORY.md` (first 200 lines load every
session; worktrees share the repo's memory dir). Monthly ritual: open `/memory`
in each active project and prune — stale facts accumulate otherwise. Opt a
sensitive repo out with `{"autoMemoryEnabled": false}` in its settings.

`install/post.sh` also registers the Linear and PostHog MCP servers at user
scope (idempotent), so every Claude Code session has them; sign in with `/mcp`.

Feature worktrees are created by hand (`git worktree add`) plus
`tmux-sessionizer` to open a session on the new directory.

## Personal config

`stow/git/.gitconfig` ships my identity. On a work machine, override it in
`~/.gitconfig.local` (loaded last, untracked):

```ini
[user]
	email = you@work.com
```

## Adding a new tool

1. Create `stow/<tool>/<path-relative-to-$HOME>/<config>`.
2. Append the package name to `STOW_PACKAGES` in the `Makefile`.
3. Add the brew formula/cask to `Brewfile`.
4. `make restow && make brew`.
