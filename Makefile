DOTFILES := $(shell pwd)
STOW_PACKAGES := zsh rex tmux nvim git mise claude

.PHONY: help setup brew backup stow unstow restow macos post bin guard unguard test clean check lint brew-drift

help:
	@echo "Targets:"
	@echo "  setup      Full bootstrap: brew + stow + macos + post"
	@echo "  brew       Install Homebrew and run 'brew bundle'"
	@echo "  backup     Move pre-existing real files out of \$$HOME (so stow can run)"
	@echo "  stow       Symlink all configs into \$$HOME"
	@echo "  unstow     Remove all symlinks"
	@echo "  restow     Re-link (use after adding/renaming files)"
	@echo "  macos      Apply macOS defaults"
	@echo "  post       Post-install steps (TPM, mise plugins)"
	@echo "  bin        Symlink bin/ scripts to ~/.local/bin"
	@echo "  guard      Install and load the memory-guard launchd agent (run 'make bin' first; idempotent)"
	@echo "  unguard    Unload and remove the memory-guard launchd agent"
	@echo "  test       Run the tests (agent-chrome, claude-guard, heavy, memory-guard, install)"
	@echo "  check      Verify: stow dry-run + brew bundle check + shell startup time"
	@echo "  lint       shellcheck + shfmt over every script"
	@echo "  brew-drift Show packages installed but not in the Brewfile (dry run)"

setup: brew stow bin macos post guard
	@echo ""
	@echo "Done. Restart your terminal."

brew:
	@bash install/bootstrap.sh

backup:
	@bash install/backup.sh

stow:
	@command -v stow >/dev/null || { echo "stow missing — run 'make brew' first"; exit 1; }
	@for pkg in $(STOW_PACKAGES); do \
		echo "stow $$pkg"; \
		stow --dir=stow --target=$$HOME --restow $$pkg; \
	done

unstow:
	@for pkg in $(STOW_PACKAGES); do \
		echo "unstow $$pkg"; \
		stow --dir=stow --target=$$HOME --delete $$pkg; \
	done

restow: unstow stow

macos:
	@bash install/macos.sh

post:
	@bash install/post.sh

bin:
	@mkdir -p $$HOME/.local/bin
	@for f in bin/*; do \
		name=$$(basename $$f); \
		ln -sfn $(DOTFILES)/$$f $$HOME/.local/bin/$$name; \
		echo "linked $$name"; \
	done

guard: bin
	@bash install/memory-guard.sh install

unguard:
	@bash install/memory-guard.sh uninstall

test:
	@bash tests/run.sh

check:
	@echo "── stow dry-run ──"
	@for pkg in $(STOW_PACKAGES); do \
		stow --dir=stow --target=$$HOME --restow --simulate $$pkg || exit 1; \
	done
	@echo "ok"
	@echo "── brew bundle check ──"
	@brew bundle check --file=Brewfile --verbose || true
	@echo "── shell startup ──"
	@if command -v hyperfine >/dev/null; then \
		hyperfine --warmup 3 --min-runs 5 'zsh -i -c exit'; \
	else \
		time zsh -i -c exit; \
	fi

lint:
	@shellcheck install/*.sh bin/* tests/*.sh stow/claude/.claude/statusline.sh
	@shfmt -d -i 2 -ci install/*.sh bin/* tests/*.sh stow/claude/.claude/statusline.sh
	@echo "lint ok"

brew-drift:
	@echo "Installed but not declared in the Brewfile (nothing is removed):"
	@brew bundle cleanup --file=Brewfile || true
