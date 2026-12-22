#!/usr/bin/env bash
#
# Idempotent bootstrap for the work MacBook Pro.
#
# Constraint #1: this machine NEVER installs or runs Claude Code, CLI or IDE
# extension. It is a pure client — SSH, Mosh, Ghostty, VS Code Remote-SSH —
# nothing that executes Claude Code LOCALLY. Do not add a Claude Code install
# step to this script.
#
# Reaching the session running on the server is not a violation of that and is
# the reason this machine exists: claude-attach/claude-env ship here, they just
# SSH. The check at the bottom of this script verifies the constraint the way
# it is actually stated — nothing installed — rather than by the absence of
# files named claude-*.
#
# Constraint #2: this machine uses OpenVPN only, never Tailscale. Do not add
# it to this script.
#
# Everything else here is the same general terminal/editor layer every other
# machine gets — see docs/terminal-and-editor-defaults.md. This machine IS a
# normal chezmoi target; the Claude-specific dotfiles are what get excluded
# (by dotfiles/.chezmoiignore.tmpl), not chezmoi itself.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

if ! command -v brew >/dev/null 2>&1; then
  log "Homebrew not found. Install it first: https://brew.sh"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brew.sh
source "${SCRIPT_DIR}/lib/brew.sh"
# shellcheck source=lib/herdr.sh
source "${SCRIPT_DIR}/lib/herdr.sh"
# shellcheck source=lib/rex.sh
source "${SCRIPT_DIR}/lib/rex.sh"

log "Updating Homebrew"
brew update

# Same general-layer CLI tooling as every other machine — this laptop is
# excluded from the Claude Code layer, not from the terminal/editor defaults.
# Deliberately NO tailscale here (constraint #2).
log "Installing CLI tools"
ensure_formula mosh                    mosh
ensure_formula chezmoi                 chezmoi
ensure_formula ripgrep                 rg
ensure_formula fd                      fd
ensure_formula bat                     bat
ensure_formula eza                     eza
ensure_formula fzf                     fzf
ensure_formula starship                starship
ensure_formula zsh-autosuggestions
ensure_formula zsh-syntax-highlighting
# gh authenticates the clone of the private second-brain vault below, and the
# pushes the Obsidian Git plugin makes from it. The probe matters here: a work
# laptop may well already have gh, logged in to a work account — see
# docs/client-work-setup.md §7 for adding the personal one alongside it.
ensure_formula gh                      gh

# herdr, for the same reason mosh is here and by the same rule as
# claude-attach: it is a multiplexer client that draws terminals owned by the
# SERVER. It does not install, bundle or execute Claude Code, so it does not
# touch constraint #1 — the check at the bottom of this script is what enforces
# that, and it enforces it by looking for claude itself, not for tool names.
#
# Pinned and checksum-verified from the release binary rather than brewed;
# see provision/lib/herdr.sh for why the version lives in one shared place.
log "Installing herdr"
ensure_herdr

# Rex for Mac, the native client for the Rex server on the always-on host (it
# runs beside herdr during the trial). Homebrew has a cask, `rex-app`, so there
# is no dmg to script: ensure_cask skips an app that is already in /Applications
# however it got there, and the app updates itself (the cask is auto_updates).
# The cask also links the `rex` CLI into Homebrew's bin.
#
# It is a client of the SERVER's sessions and runs no agent locally, so it does
# not touch the rule below.
# Constraint #1 below (no Claude Code here) is unaffected for the same reason
# herdr is not: Rex for Mac only draws terminals the server owns. Constraint #2
# (no Tailscale) holds too: this machine reaches the server over the LAN or
# OpenVPN, and `Host claude-server` in ~/.ssh/config.local says which address.
log "Installing Rex for Mac"
ensure_cask rex-app Rex.app
# The server as a saved host for the rex CLI (the app still needs Add Remote
# Host once; see lib/rex.sh). Routed by ~/.ssh/config.
ensure_rex_host ubuntu-home ssh://claude-server

# Kubernetes tooling — general layer, nothing Claude-related, so it applies here
# exactly as on the other two machines. The probe argument matters more on this
# laptop than elsewhere: IT-managed machines often already have a kubectl
# installed outside Homebrew, and `brew install` would otherwise add a second
# copy that shadows it.
log "Installing Kubernetes tools"
ensure_formula kubernetes-cli          kubectl
ensure_formula krew
ensure_formula kubectx                 kubectx

# ensure_cask skips apps already installed outside brew. A work laptop very
# likely has VS Code installed by IT or by hand, and `brew install --cask`
# aborts on an existing app — which under `set -e` would kill this script
# before it ever reaches chezmoi.
log "Installing apps"
ensure_cask ghostty              "Ghostty.app"
ensure_cask visual-studio-code   "Visual Studio Code.app"
ensure_cask font-meslo-lg-nerd-font
# Obsidian opens ~/second-brain (cloned further down) as a vault. Notes are not
# Claude Code: the vault is plain markdown in a git repo, and nothing about
# reading or writing it here touches constraint #1. What stays server-only is
# the tooling that WRITES to it from Claude Code (.tools/ in the vault), which
# is only ever linked into place by the server bootstrap.
ensure_cask obsidian             "Obsidian.app"

# The "never auto-install the Claude Code IDE extension" guard is NOT patched
# in here. chezmoi copies the managed dot_config/vscode/settings.json over the
# real one at ~/Library/Application Support/Code/User/, so anything written
# directly to the real file gets replaced by the chezmoi apply below. The setting
# (claude-code.autoInstallIdeExtension: false) therefore lives in the managed
# file itself, and the shell config exports CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1
# for the "work" role.

REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/chezmoi-apply.sh
source "${SCRIPT_DIR}/lib/chezmoi-apply.sh"
# role=work selects the restricted layer set (see dotfiles/.chezmoiignore.tmpl):
# the general layer plus the SSH-client helpers, minus claude-session and plus
# the VS Code auto-install guard. No hostname has to match for this to work —
# and an unset role falls back to "restricted", which resolves identically.
apply_dotfiles work "$REPO_ROOT"
reload_rex_config

# The Obsidian vault, at ~/second-brain like on the other two machines. After
# apply_dotfiles so ~/.gitconfig is in place. Private, so before `gh auth
# login` with the personal account this warns and moves on; re-run afterwards.
# GIT_TERMINAL_PROMPT=0 so that case is a warning rather than a username prompt
# in the middle of the bootstrap.
#
# Only ensure_vault_repo is called. ensure_work_repos — the blog and the
# will-prose skill — stays server-only.
# shellcheck source=lib/repos.sh
source "${SCRIPT_DIR}/lib/repos.sh"
log "Cloning the second-brain vault"
GIT_TERMINAL_PROMPT=0 ensure_vault_repo

# Split DNS for the lab's internal zone. This machine is the one that actually
# needs it: it reaches the lab over Teleport, through the routing the server
# provides, and without this a browser can only use bare addresses.
# shellcheck source=lib/lab-dns.sh
source "${SCRIPT_DIR}/lib/lab-dns.sh"
install_lab_resolver

# What gets verified here is constraint #1 itself — that no Claude Code CLI or
# IDE extension is INSTALLED — not the absence of files with "claude" in the
# name. claude-attach and claude-env do ship here: they are SSH clients that
# run claude on the server, which is the whole point of this machine. The file
# that would run it locally (claude-session) is server-only.
log "Verifying Claude Code is not installed on this machine"
LEAKED=0

if command -v claude >/dev/null 2>&1; then
  log "ERROR: a 'claude' executable is on PATH at $(command -v claude) — this machine must never have the CLI installed"
  LEAKED=1
fi

# Not on PATH is not the same as not installed: the native installer and npm
# both have well-known locations that a login shell might not have picked up.
for f in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" \
         "/usr/local/bin/claude" "/opt/homebrew/bin/claude"; do
  if [ -e "$f" ]; then
    log "ERROR: ${f} exists — uninstall the Claude Code CLI from this machine"
    LEAKED=1
  fi
done

# The IDE extension is the other install path, and the one that appears without
# anyone deciding to install it. autoInstallIdeExtension:false in the managed
# settings.json plus CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1 are meant to prevent
# it; this checks whether they held.
if command -v code >/dev/null 2>&1; then
  if code --list-extensions 2>/dev/null | grep -qi '^anthropic\.claude-code$'; then
    log "ERROR: the Claude Code VS Code extension is installed — remove it with: code --uninstall-extension anthropic.claude-code"
    LEAKED=1
  fi
fi

# The local files that would execute claude. Their presence means the role in
# ~/.config/chezmoi/chezmoi.toml is wrong, not that anything is installed yet.
# herdr-main-workspace is the herdr path's equivalent of claude-session — it
# starts claude in a local herdr pane — so it is server-only for exactly the
# same reason and is checked here for exactly the same reason.
for f in "$HOME/.local/bin/claude-session" "$HOME/.local/bin/herdr-main-workspace"; do
  if [ -e "$f" ]; then
    log "ERROR: ${f} exists — check [data] role in ~/.config/chezmoi/chezmoi.toml"
    LEAKED=1
  fi
done

if [ "$LEAKED" -eq 0 ]; then
  log "OK: no Claude Code CLI or IDE extension on this machine"
fi

log "Done. See docs/client-work-setup.md for the OpenVPN import and other manual steps."
