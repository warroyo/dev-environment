#!/usr/bin/env bash
#
# Nightly backups of the outfit picker, on their own (docs/outfit-picker.md).
#
#   ./provision/outfit-picker-backup-setup.sh
#
# Idempotent. Run it again after adding ~/.secrets/outfit-picker/r2.env, to
# create the off-site repository. It ends with a first backup.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your own user, not root: the backups and their password belong to you." >&2
  exit 1
fi
SUDO="sudo"

# shellcheck source=lib/outfit-picker.sh
source "${SCRIPT_DIR}/lib/outfit-picker.sh"

log "Setting up the outfit picker's backups"
install_outfit_picker_backup

log "Running the first backup"
"${OUTFIT_PICKER_DIR}/backup" run

log "Done. Check with:"
log "  systemctl list-timers outfit-picker-backup.timer"
log "  ${OUTFIT_PICKER_DIR}/backup restic nas snapshots"
