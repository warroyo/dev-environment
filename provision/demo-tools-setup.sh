#!/usr/bin/env bash
#
# The CLI demo recording tools on the server, on their own (docs/cli-demos.md).
#
#   ./provision/demo-tools-setup.sh
#
# server-bootstrap.sh runs the same step; this exists so a version bump in
# lib/demo-tools.sh can be applied without re-running the whole bootstrap.
# Idempotent.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your own user, not root: the tools go in your ~/.local/bin." >&2
  exit 1
fi
SUDO="sudo"

# shellcheck source=lib/demo-tools.sh
source "${SCRIPT_DIR}/lib/demo-tools.sh"

log "Installing the CLI demo tools"
install_demo_tools

log "Done. demo-render and the other demo-* scripts come with the dotfiles: chezmoi apply"
