# Review instructions

Failure in this repo means a secret in a public file, or a setting that lets a Claude Code session do more than it could before. That's always Important.

- A claim about behavior needs a file and a line as evidence.
- If a bug is part of a pattern, say so, so every case gets fixed.
- When `stow/claude/.claude/settings.json` changes, check each rule against the tiers in `stow/claude/.claude/CLAUDE.md`, and that every `autoMode` list it sets holds `"$defaults"`: a list without it replaces the built-in rules.
- When `bin/claude-guard` or `bin/git-protect-main` changes, check every form it has to refuse: `git -C <dir> push`, `gh -R <repo> pr merge` and `gh api .../merge`.
- Skip lockfiles and anything CI already checks: `shellcheck`, `shfmt` and the stow smoke test.
- Style and naming are a Nit. Report five of those at most.
