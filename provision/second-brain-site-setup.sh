#!/usr/bin/env bash
#
# The second-brain site on the server, on its own (docs/second-brain-site.md).
#
#   ./provision/second-brain-site-setup.sh
#
# server-bootstrap.sh runs the same step; this exists so the site can be set up
# or moved to a new Quartz release without re-running the whole bootstrap.
# Idempotent: bump SECOND_BRAIN_SITE_QUARTZ_IMAGE in lib/second-brain-site.sh
# and re-run it. Needs Docker, and `gh auth login` the first time, to register
# the deploy key.
set -euo pipefail

log() { printf '\n==> %s\n' "$1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your own user, not root: the service and its key belong to you." >&2
  exit 1
fi
SUDO="sudo"

# shellcheck source=lib/second-brain-site.sh
source "${SCRIPT_DIR}/lib/second-brain-site.sh"

log "Installing the second-brain site"
install_second_brain_site

log "Done. Check with:"
log "  curl -sI http://127.0.0.1:8098/"
log "  systemctl status second-brain-site --no-pager"
log "  docker compose -p second-brain-site logs sync"
log "  tailscale serve status"
