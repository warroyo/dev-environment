#!/usr/bin/env bash
# Applies the chezmoi source twice and asserts the second run is a no-op, then
# checks that the role's exclusions actually took effect. Runs inside the
# container built by ../Dockerfile; see that file for usage.
set -euo pipefail

ROLE="${ROLE:-restricted}"
SRC="$HOME/dotfiles-src"
CFG="$HOME/.config/chezmoi/chezmoi.toml"

mkdir -p "$(dirname "$CFG")"
cat >"$CFG" <<EOF
sourceDir = "${SRC}"

[data]
  role = "${ROLE}"
EOF

echo "== role: ${ROLE} =="

echo "-- first apply --"
chezmoi apply

echo "-- second apply (must be a no-op) --"
# run_after scripts always show in a dry run, so they are left out.
CHANGES="$(chezmoi apply --dry-run --verbose --exclude=scripts 2>&1 || true)"
if [ -n "$(printf '%s' "$CHANGES" | tr -d '[:space:]')" ]; then
  echo "FAIL: second apply is not idempotent; it would still change:"
  printf '%s\n' "$CHANGES"
  exit 1
fi
echo "OK: idempotent"

# --- role exclusions -------------------------------------------------------
# These are SSH clients (and their aliases) — they run claude on the SERVER and
# nothing locally, so every role gets them, including the restricted ones that
# must never have the CLI installed. What a restricted role must NOT get is
# claude-session, the wrapper that execs claude in the current shell.
client_files=(.local/bin/claude-env .local/bin/claude-vscode .config/shell/source/70_claude.sh)
fail=0

expect_absent() {
  if [ -e "$HOME/$1" ]; then echo "FAIL: $1 should NOT exist for role=$ROLE"; fail=1
  else echo "OK: $1 correctly absent"; fi
}
expect_present() {
  if [ -e "$HOME/$1" ]; then echo "OK: $1 present"
  else echo "FAIL: $1 SHOULD exist for role=$ROLE"; fail=1; fi
}

for f in "${client_files[@]}"; do expect_present "$f"; done

# claude-session starts the server's own session. The point of the whole exclusion mechanism: an unrecognised role
# must behave like the work laptop, not like the server.
if [ "$ROLE" = "server" ]; then expect_present .local/bin/claude-session
else expect_absent .local/bin/claude-session; fi

# Same rule, same reason: claude-open starts a session running claude here, and
# it is server-only, since a client has no Claude Code to open. The retired
# claude-telegram-bot must be gone everywhere (dotfiles/.chezmoiremove).
if [ "$ROLE" = "server" ]; then expect_present .local/bin/claude-open; else expect_absent .local/bin/claude-open; fi
expect_absent .local/bin/claude-telegram-bot
expect_absent .local/bin/claude-attach

# Every role gets the Rex config: the Mac app runs actions from its own copy.
expect_present .config/rex/init.lua

# Claude Code runs on the server and, for browser demos, on the personal Mac.
# The lab permission rules are merged into its settings there
# (modify_settings.json): the admin-SSH deny must be there on both, and nothing
# of Claude Code's should appear anywhere else.
if [ "$ROLE" = "server" ] || [ "$ROLE" = "personal" ]; then
  expect_present .claude/CLAUDE.md
  expect_present .claude/skills/homelab/SKILL.md
  expect_present .local/bin/backlog-add
  expect_present .claude/settings.json
  grep -qF '"Bash(ssh *-admin*)"' "$HOME/.claude/settings.json" \
    || { echo "FAIL: lab deny rules missing from .claude/settings.json"; exit 1; }
else
  # chezmoi leaves empty folders behind, so look for files.
  if [ -n "$(find "$HOME/.claude" -type f 2>/dev/null)" ]; then
    echo "FAIL: ~/.claude has files for role=$ROLE"; fail=1
  else echo "OK: nothing in ~/.claude"; fi
  expect_absent .local/bin/backlog-add
fi

# Lab passwords, Codex and the terminal recorder stay on the server. The browser
# recorder is the personal Mac's alone.
server_files=(.claude/skills/lab-creds .claude/skills/hermes .claude/skills/spanish .codex/AGENTS.md
  .local/bin/codex-open .local/bin/demo-render .local/bin/demo-prelude.sh .local/bin/demo-terminal)
mac_files=(.local/bin/demo-take .local/share/demo-take/demo-take.mjs .local/share/demo-take/example/take.json
  .claude/skills/browser-demo/SKILL.md)
for f in "${server_files[@]}"; do
  if [ "$ROLE" = "server" ]; then expect_present "$f"; else expect_absent "$f"; fi
done
for f in "${mac_files[@]}"; do
  if [ "$ROLE" = "personal" ]; then expect_present "$f"; else expect_absent "$f"; fi
done

# The VS Code auto-install guard is the counterpart — deployed exactly where
# Claude Code must never be installed.
case "$ROLE" in
  server|personal) expect_absent .config/shell/source/70_work_guard.sh ;;
  *)               expect_present .config/shell/source/70_work_guard.sh ;;
esac

if [ "$ROLE" = "personal" ]; then expect_present .local/bin/paste-image
else expect_absent .local/bin/paste-image; fi

if [ "$ROLE" = "server" ]; then expect_present .config/shell/source/60_browser.sh
else expect_absent .config/shell/source/60_browser.sh; fi

# lab-ssh-config reads the tailnet, which only the server and personal machines
# join. The ssh config's Include of its output follows the same rule.
case "$ROLE" in
  server|personal)
    expect_present .local/bin/lab-ssh-config
    grep -q '^Include ~/.ssh/config.d/\*' "$HOME/.ssh/config" \
      && echo "OK: ssh config includes config.d" \
      || { echo "FAIL: ssh config is missing the config.d Include"; fail=1; } ;;
  *)
    expect_absent .local/bin/lab-ssh-config ;;
esac

# Applies to every role: the general layer, and the tier-1 env file.
expect_present .zshenv
expect_present .zshrc
expect_present .gitconfig
expect_present .config/shell/source/50_aliases.sh

# --- shell actually loads --------------------------------------------------
echo "-- interactive zsh smoke test --"
if zsh -i -c 'exit 0' 2>&1 | grep -vE "can't change option: zle" | grep -q .; then
  echo "FAIL: interactive zsh emitted errors:"
  zsh -i -c 'exit 0' 2>&1 | grep -vE "can't change option: zle"
  fail=1
else
  echo "OK: interactive zsh starts cleanly"
fi

# Tier 1 must provide PATH to NON-interactive shells — the bug that motivated
# splitting .zshenv out of .zshrc.
if zsh -c 'case ":$PATH:" in *":$HOME/.local/bin:"*) exit 0;; *) exit 1;; esac'; then
  echo "OK: ~/.local/bin on PATH in a non-interactive shell"
else
  echo "FAIL: ~/.local/bin missing from PATH in non-interactive zsh"
  fail=1
fi

exit "$fail"
