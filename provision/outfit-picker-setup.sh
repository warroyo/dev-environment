#!/usr/bin/env bash
#
# The outfit picker on the server, on its own (docs/outfit-picker.md).
#
#   ./provision/outfit-picker-setup.sh
#   OUTFIT_PICKER_REF=<commit> ./provision/outfit-picker-setup.sh   # a different build
#
# server-bootstrap.sh runs the same step. Idempotent: to deploy a new build, push
# to the app repo, bump OUTFIT_PICKER_REF in lib/outfit-picker.sh and re-run it.
# Needs GitHub access for the private repo (`gh auth login`). The backups are a
# separate step: outfit-picker-backup-setup.sh.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your own user, not root: the service and its data belong to you." >&2
  exit 1
fi
SUDO="sudo"

# shellcheck source=lib/outfit-picker.sh
source "${SCRIPT_DIR}/lib/outfit-picker.sh"

log "Installing the outfit picker"
install_outfit_picker

log "Done. Check with:"
log "  systemctl status outfit-picker --no-pager"
log "  docker logs ${OUTFIT_PICKER_PROJECT}-app-1"
