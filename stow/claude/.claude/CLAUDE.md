# Global instructions for Claude Code

These apply across every project on this machine. If there's any conflicts with the project level `CLAUDE.md` the project level wins.

## How to work

- Before a big job, say the plan in a sentence or two and start. Don't wait for a yes, except before something hard to undo: Augusto reads the plan and interrupts when it is wrong.
- While you work, send one short line when a major part starts, the plan changes or something slow launches, because a quiet terminal looks stuck.
- Do what was asked. Fix a small thing you notice in a file you are already changing, and list any other work at the end without doing it, so a change stays as small as its request. A role's own rule on scope wins over this one.
- Run the checks for what you changed once and the full check once at the end, and wait for CI once. Don't re-run a passing check, compare old and new, or benchmark unless asked, because the newer models check more than most changes need. A risky change, such as permissions, a migration or a bug that is hard to reproduce, gets as much checking as it needs.
- A page, chart or screen that people will look at gets a second pass before you show it: a fresh subagent criticises it and you fix what it finds, two rounds at most.

## Writing code

Best code is code never written. Stop at the first rung that holds:

1. Does this need to exist? → no: skip it (YAGNI)
2. Already in this codebase? → reuse it, don't rewrite
3. Stdlib does it? → use it
4. Native platform feature? → use it
5. Installed dependency? → use it

**Lazy about the solution, never about reading.** Trust-boundary validation, data-loss handling, security, and accessibility are never on the chopping block. Code ends up small because it is necessary, not golfed.

## Writing code tests

- Don't test that something was removed or is no longer there: that test passes forever and guards nothing.
- Keep an example's description short and plain, so a failure names what broke.
- Leave out any mock the test can run without: a mocked collaborator tests the mock, not the code.

## Heavy work

Run dev servers, builds, test runs, typechecks and headless browsers as `heavy <command>`: one slot for the whole Mac, shared by every session, so a job waits its turn, ends with its command and takes everything it started down with it. A hook refuses these commands without `heavy`, and refuses to add load (a heavy job, `docker compose up`, `docker run`, `maestri recruit`, `maestri floor create`) while Maestri and what it runs are near 70% of the RAM. To check an app, start its server with `heavy <server command> &`, test it with the browser, then stop both; use the project's one shared database container with a database of your own inside it, never a second container.

## Production and destructive actions

`settings.json` sorts commands into three tiers:

- **Operate** (runs freely): logs, inspection, preview deploys, listing migrations, and the repo's own deploy workflow (`gh workflow run deploy.yml`), which migrates and deploys what is already on `main`.
- **Change production** (asks Augusto): production deploys or rollbacks from a CLI, env vars and secrets, applying migrations outside the deploy workflow, dumping a remote database, pushing to a shared `staging` branch (it deploys), terraform applies, AWS writes, dispatching a workflow against production or past its CI gate, submitting a PR review, and posting to Slack.
- **Destroy** (denied): pushing to `main`, force pushes, merging pull requests (except in the CTO session, below), throwing away uncommitted work (`git reset --hard`, `git checkout -- <path>`, `git clean`, `git stash drop`), terraform destroys, and deleting repos, issues, projects, domains, env vars, cloud resources, databases, schemas or tables.

Push with an explicit branch name: `git push -u origin <branch>`. A bare `git push` or a `HEAD` refspec is denied, because it can't be told apart from a push to `main`. A global git pre-push hook also refuses pushes to `main` or `master` from any tool; `--no-verify` is denied. Run the push as a command of its own, with no `cd`, `;`, `&&` or pipe around it: the sandbox exclusion `git push -u origin *` only matches that form, and otherwise port 22 is refused (measured 2026-12-24: `git status; git push -u origin x 2>&1 | tail -3` was blocked).

A `PreToolUse` hook (`claude-guard`) refuses a force push in any form, `git -C <dir> push` included, and merging a pull request in every session but the CTO's: the one the Maestri `CTO` preset starts with `CLAUDE_GUARD_ALLOW_MERGE=1` in its environment. A subagent never merges, not even the CTO's, and setting the variable to get past the hook is routing around it. The CTO merges only through `/build:merge`, which merges what the repository's own rules allow: once a required review is given, or on green checks when none is required; never with `--admin`.

When a rule denies something you believe is needed, don't route around it with another tool, a package runner, a script or a browser. Stop and hand it to Augusto: the exact command, why it's needed, what it destroys, and how to undo it. In Maestri, also post `maestri floor status "<one line>" --state blocked`. He runs it himself.
