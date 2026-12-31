#!/usr/bin/env bash
# Idempotent bootstrap for the personal MacBook Air — the full client of
# the server's Claude Code sessions, reached over Tailscale, plus a local Claude
# Code for browser demos (docs/browser-demos.md). Safe to re-run any time.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

if ! command -v brew >/dev/null 2>&1; then
  log "Homebrew not found. Install it first: https://brew.sh"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brew.sh
source "${SCRIPT_DIR}/lib/brew.sh"
# shellcheck source=lib/herdr-removal.sh
source "${SCRIPT_DIR}/lib/herdr-removal.sh"
# shellcheck source=lib/rex.sh
source "${SCRIPT_DIR}/lib/rex.sh"

log "Updating Homebrew"
brew update

# The ripgrep/fd/bat/eza/fzf set is the general layer's CLI tooling — the same
# tools server-bootstrap.sh installs, so the aliases work identically
# everywhere. Second argument is a binary that proves the tool is already
# present some other way.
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
# gh is what authenticates the clone of the private second-brain vault below,
# and the pushes the Obsidian Git plugin makes from it afterwards.
ensure_formula gh                      gh

# Browser demos: demo-take is a Node program that drives Chrome and cuts with
# ffmpeg. jq is for the Claude Code status line and the backlog scripts.
ensure_formula node                    node
ensure_formula ffmpeg                  ffmpeg
ensure_formula jq                      jq

# Rex for Mac, the native client for the Rex server on the always-on host.
# Homebrew has a cask, `rex-app`, so there is no dmg to script: ensure_cask skips an app that is already in /Applications
# however it got there, and the app updates itself (the cask is auto_updates).
# The cask also links the `rex` CLI into Homebrew's bin.
#
# It is a client of the SERVER's sessions and runs no agent locally.
log "Installing Rex for Mac"
ensure_cask rex-app Rex.app
# The server as a saved host for the rex CLI (the app still needs Add Remote
# Host once; see lib/rex.sh). Routed by ~/.ssh/config.
ensure_rex_host ubuntu-home ssh://claude-server

# Rex replaced herdr on 2026-12-27.
remove_herdr

# Kubernetes tooling, matching what server-bootstrap.sh installs by hand there
# (no Homebrew on the server, so those are release tarballs). The `k` alias and
# krew's PATH entry are in the shared shell config, so they light up as soon as
# these exist. kubectl's formula is named kubernetes-cli; kubectx's ships both
# kubectx and kubens.
log "Installing Kubernetes tools"
ensure_formula kubernetes-cli          kubectl
ensure_formula krew
ensure_formula kubectx                 kubectx

# Tailscale on macOS: the GUI app (App Store or direct download) and the
# `tailscale` Homebrew FORMULA are two separate things that each ship their own
# daemon. Installing the formula alongside an existing app gives you two
# tailscaled instances fighting over the same tunnel. If the app is present,
# leave it alone — it is the normal way to run Tailscale on a Mac, and it
# provides the CLI too (see 40_path.sh, which puts it on PATH).
log "Tailscale"
if [ -d "/Applications/Tailscale.app" ] || [ -d "$HOME/Applications/Tailscale.app" ]; then
  echo "  Tailscale.app already installed — not installing the brew formula"
  echo "  (the app ships its own daemon; running both would conflict)"
elif brew list --formula tailscale >/dev/null 2>&1; then
  echo "  tailscale formula already installed"
  sudo brew services start tailscale >/dev/null 2>&1 || true
else
  echo "  installing the Tailscale app"
  ensure_cask tailscale-app "Tailscale.app"
fi

# The Nerd Font is installed on the CLIENTS, not the server: the Mac's terminal
# renders the glyphs, the headless server draws nothing.
log "Installing apps"
ensure_cask ghostty              "Ghostty.app"
ensure_cask visual-studio-code   "Visual Studio Code.app"
ensure_cask font-meslo-lg-nerd-font
# Obsidian opens ~/second-brain (cloned further down) as a vault. Both Macs get
# it; the server is headless and only holds the clone.
ensure_cask obsidian             "Obsidian.app"
ensure_cask google-chrome        "Google Chrome.app"

if command -v code >/dev/null 2>&1; then
  log "Installing VS Code Remote-SSH extension"
  code --install-extension ms-vscode-remote.remote-ssh --force
else
  log "WARNING: 'code' CLI not on PATH yet. In VS Code, run 'Shell Command: Install code command in PATH' from the command palette, then re-run this script."
fi

REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/chezmoi-apply.sh
source "${SCRIPT_DIR}/lib/chezmoi-apply.sh"
apply_dotfiles personal "$REPO_ROOT"
reload_rex_config

# The Obsidian vault. After apply_dotfiles so ~/.gitconfig is in place, and at
# ~/second-brain to match the server, where dev-log-entry writes into the same
# repo. Private, so on a first run — before `gh auth login` — this warns and
# moves on; re-run afterwards. GIT_TERMINAL_PROMPT=0 so that case is a warning
# rather than a username prompt in the middle of the bootstrap.
# shellcheck source=lib/repos.sh
source "${SCRIPT_DIR}/lib/repos.sh"
log "Cloning the second-brain vault"
GIT_TERMINAL_PROMPT=0 ensure_vault_repo

# Claude Code, for browser demos only: the server stays the always-on host
# (docs/ARCHITECTURE.md). After apply_dotfiles, so the permission rules are in
# place before the first session. Logging in is manual.
log "Claude Code"
if command -v claude >/dev/null 2>&1 || [ -x "$HOME/.local/bin/claude" ]; then
  echo "  already installed"
else
  curl -fsSL https://claude.ai/install.sh | bash \
    || echo "  WARNING: the install failed. Re-run this script." >&2
fi
log "Linking the vault's skills and will-prose"
link_vault_tooling
GIT_TERMINAL_PROMPT=0 ensure_repo warroyo/will-prose "$HOME/workspace/will-prose"
update_repo_if_clean "$HOME/workspace/will-prose"
link_skill "$HOME/workspace/will-prose" will-prose

# The packages demo-take needs, at the versions in its package-lock.json.
log "Installing demo-take's packages"
(cd "$HOME/.local/share/demo-take" && npm ci --ignore-scripts --no-audit --no-fund) \
  || echo "  WARNING: npm ci failed, so demo-take will not run. Re-run this script." >&2

# Split DNS for the lab's internal zone, over the tailnet.
#
# This used to be useful on the home LAN only: the server routed the lab for
# LAN clients, the tailnet carried no such route, and off the LAN the resolver
# entry was dead but harmless. The server now advertises the lab subnet as a
# tailnet subnet route, so both halves — the route and the names — work from
# anywhere the tailnet reaches.
#
# The server's tailnet address is resolved here rather than written down. That
# needs `tailscale up` to have happened, which on a first run it has not, so
# failing to resolve it is a skip with instructions rather than a fatal error.
# shellcheck source=lib/lab-dns.sh
source "${SCRIPT_DIR}/lib/lab-dns.sh"

# One source of truth for the server's tailnet name: the same value the managed
# SSH config templates into `Host claude-server`.
SERVER_HOST="${SERVER_HOST:-$(awk -F'"' '/^serverHost:/ {print $2}' "${REPO_ROOT}/dotfiles/.chezmoidata.yaml")}"

# The LAN address goes in second, so the zone still resolves at home when
# Tailscale is off. Away from home with Tailscale off, neither answers — the
# server is unreachable either way — and `timeout 3` bounds the wait.
if tailnet_ip="$(lab_dns_server_over_tailscale "$SERVER_HOST")"; then
  log "Lab split DNS over the tailnet (${SERVER_HOST} is ${tailnet_ip}), LAN fallback ${LAB_DNS_LAN_SERVER}"
  LAB_DNS_SERVER="${tailnet_ip} ${LAB_DNS_LAN_SERVER}"
  install_lab_resolver
else
  log "Skipping lab split DNS: ${SERVER_HOST} does not resolve on the tailnet"
  echo "  Sign in first ('tailscale up' — see docs/client-personal-setup.md §2),"
  echo "  then re-run this script. Any /etc/resolver/ entry from an earlier run"
  echo "  is left alone, so it may still hold a stale address."
fi

# An SSH key on the server, because its sshd takes keys only
# (server-bootstrap.sh). Over the tailnet Tailscale SSH needs none, but the
# LAN path at home goes to sshd, and this Mac used a password there until
# 2026-10-31.
#
# ssh-keygen asks for a passphrase. The key is appended over ssh rather than
# with ssh-copy-id: over the tailnet, Tailscale SSH accepts ssh-copy-id's
# key-only probe without looking at the key, so ssh-copy-id would report the
# key as already installed and copy nothing.
log "SSH key on ${SERVER_HOST}"
SSH_KEY="$HOME/.ssh/id_ed25519"
if [ ! -f "$SSH_KEY" ]; then
  ssh-keygen -t ed25519 -C "$(scutil --get LocalHostName 2>/dev/null || hostname)" -f "$SSH_KEY"
fi
# The server-side command is single-quoted on purpose: it runs there.
# shellcheck disable=SC2016
if ssh -o ConnectTimeout=10 "$SERVER_HOST" \
     'umask 077; mkdir -p ~/.ssh; k="$(cat)"; grep -qxF "$k" ~/.ssh/authorized_keys 2>/dev/null || printf "%s\n" "$k" >> ~/.ssh/authorized_keys' \
     <"${SSH_KEY}.pub"; then
  echo "  ${SSH_KEY}.pub is in ${SERVER_HOST}:~/.ssh/authorized_keys"
else
  echo "  WARNING: could not reach ${SERVER_HOST} to install the key. Re-run this"
  echo "  script once it is reachable: the server's sshd no longer takes passwords."
fi

log "Done. See docs/client-personal-setup.md for the remaining manual steps (tailscale up, etc.)."
