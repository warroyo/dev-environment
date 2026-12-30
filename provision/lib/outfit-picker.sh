#!/usr/bin/env bash
# The outfit picker (github.com/warroyo/wardrobe, private): the household
# wardrobe web app and its nightly backups (docs/outfit-picker.md).
#
#   install_outfit_picker          clones the private repo at a pinned ref, builds
#                                  the image on this host, writes the compose file
#                                  and the systemd unit, takes over the data of a
#                                  copy run from a checkout, starts the service
#                                  and publishes it with `tailscale serve`
#   install_outfit_picker_backup   makes the backup password once, writes the
#                                  backup script and its systemd timer, and
#                                  creates the repositories
#
# Expects the caller to have defined `log` and `$SUDO`, same as
# lib/spanish-tutor.sh, whose shape this follows.
#
# APP
#
#   ~/.local/share/outfit-picker/src/              clone of the app repo, at the ref
#   ~/.local/share/outfit-picker/compose.yaml      generated
#   ~/.local/share/outfit-picker/data/             outfit.db, images/
#   ~/.local/share/outfit-picker/before-update/    the database before each new build
#   ~/.secrets/litellm/outfit-picker.key           made by lib/litellm.sh (LITELLM_CLIENTS)
#   ~/.secrets/outfit-picker/drive-key.json        written by hand: Google service account
#
# The two keys are mounted read-only and never read here. Without one of them
# the app still runs, with the stylist or Drive switched off.
#
# The compose project is outfit-picker-live. A checkout of the app repo uses the
# project name outfit-picker, so `make up` or `make down` there never touches
# this container.
#
# NETWORK
#
# Host networking (it reaches LiteLLM on 127.0.0.1:4000). It listens on port 8097
# of 127.0.0.1 and of this machine's wired LAN address only, never 0.0.0.0: this
# box also carries the client VPN. The app has no login. On the LAN it answers
# only the networks in OUTFIT_PICKER_NETWORKS, over plain HTTP. On the tailnet
# `tailscale serve` gives https://<this host>.<tailnet>.ts.net:8444/ to every
# tailnet member. Never `tailscale funnel`.
#
# BACKUPS
#
# restic, run from its container image, so nothing is installed on the host.
# Everything is encrypted before it leaves this machine, and old versions are
# kept. Two independent repositories:
#
#   nas   /mnt/nas/backups/outfit-picker. Covers a dead disk. The share is open
#         to other machines on the LAN, so they could delete it, not read it.
#   r2    a Cloudflare R2 bucket. Covers losing the house. Used only when
#         ~/.secrets/outfit-picker/r2.env exists.
#
# What is saved: a consistent copy of outfit.db (SQLite's backup API, since a
# file copy of a live database can be torn) and the stored pictures. The copies
# the app makes for its pages (tile-*, view-*) are left out: it makes them again.
#
# SECRETS (~/.secrets/outfit-picker/)
#
#   restic-password   made here once and never changed. WITHOUT IT THE BACKUPS
#                     CANNOT BE OPENED, and this machine is what they protect
#                     against losing, so a copy belongs in a password manager.
#   r2.env            written by hand: R2_ACCOUNT_ID, R2_BUCKET,
#                     AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY

# Bump to deploy a new build: a commit hash of warroyo/wardrobe, written out
# in full. Then re-run provision/outfit-picker-setup.sh.
OUTFIT_PICKER_REF="${OUTFIT_PICKER_REF:-24c30669d75e9caead8dc080f113b710a205385d}"
OUTFIT_PICKER_REPO="${OUTFIT_PICKER_REPO:-warroyo/wardrobe}"
OUTFIT_PICKER_REPO_URL="${OUTFIT_PICKER_REPO_URL:-https://github.com/${OUTFIT_PICKER_REPO}.git}"
OUTFIT_PICKER_DIR="${OUTFIT_PICKER_DIR:-$HOME/.local/share/outfit-picker}"
OUTFIT_PICKER_DATA="${OUTFIT_PICKER_DATA:-${OUTFIT_PICKER_DIR}/data}"
OUTFIT_PICKER_SECRETS_DIR="${OUTFIT_PICKER_SECRETS_DIR:-$HOME/.secrets/outfit-picker}"
OUTFIT_PICKER_DRIVE_KEY="${OUTFIT_PICKER_DRIVE_KEY:-${OUTFIT_PICKER_SECRETS_DIR}/drive-key.json}"
OUTFIT_PICKER_LLM_KEY="${OUTFIT_PICKER_LLM_KEY:-$HOME/.secrets/litellm/outfit-picker.key}"
OUTFIT_PICKER_MODEL="${OUTFIT_PICKER_MODEL:-local-qwen}"
OUTFIT_PICKER_PORT="${OUTFIT_PICKER_PORT:-8097}"
OUTFIT_PICKER_HTTPS_PORT="${OUTFIT_PICKER_HTTPS_PORT:-8444}"
OUTFIT_PICKER_URL="http://127.0.0.1:${OUTFIT_PICKER_PORT}"
# This machine's address on the wired lab network. Empty: found in LAN_PREFIX.
OUTFIT_PICKER_LAN_PREFIX="${OUTFIT_PICKER_LAN_PREFIX:-10.10.2.}"
OUTFIT_PICKER_LAN_ADDRESS="${OUTFIT_PICKER_LAN_ADDRESS:-}"
# Who may open it on the LAN: the wired lab network and home Wi-Fi.
OUTFIT_PICKER_NETWORKS="${OUTFIT_PICKER_NETWORKS:-10.10.2.0/24,192.168.1.0/24}"
# Its name in the home DNS. The app refuses any host name it was not given.
OUTFIT_PICKER_LAN_NAME="${OUTFIT_PICKER_LAN_NAME:-wardrobe.home.lab}"
OUTFIT_PICKER_PROJECT="${OUTFIT_PICKER_PROJECT:-outfit-picker-live}"
# Where the app ran before it was deployed from here. Its data is copied once.
OUTFIT_PICKER_OLD_PROJECT="${OUTFIT_PICKER_OLD_PROJECT:-outfit-picker}"
OUTFIT_PICKER_OLD_DATA="${OUTFIT_PICKER_OLD_DATA:-$HOME/workspace/outfit-picker/data}"
OUTFIT_PICKER_IMAGE_REPO="${OUTFIT_PICKER_IMAGE_REPO:-outfit-picker}"
# Set by install_outfit_picker once the ref is resolved.
OUTFIT_PICKER_IMAGE=""

OUTFIT_PICKER_NAS_MOUNT="${OUTFIT_PICKER_NAS_MOUNT:-/mnt/nas}"
OUTFIT_PICKER_NAS_REPO="${OUTFIT_PICKER_NAS_REPO:-${OUTFIT_PICKER_NAS_MOUNT}/backups/outfit-picker}"
OUTFIT_PICKER_RESTIC_IMAGE="${OUTFIT_PICKER_RESTIC_IMAGE:-restic/restic:0.20.0@sha256:93999df80d4ac6cb148e82d2ef1fe6a81996f17ff535e772723538211b31555a}"
# Host local time, after the tutor's backup at 04:10.
OUTFIT_PICKER_BACKUP_AT="${OUTFIT_PICKER_BACKUP_AT:-*-*-* 04:40:00}"

# install_outfit_picker
#
# Idempotent. Builds only when the image for the pinned commit is missing, and
# restarts only when the image, the compose file or the unit changed. The build
# comes before anything is stopped, so the app is down for seconds. Returns
# non-zero if it does not come up.
install_outfit_picker() {
  local changed=0 rc commit

  if ! command -v docker >/dev/null 2>&1; then
    log "  WARNING: docker is not installed — skipping the outfit picker."
    return 1
  fi
  [ -n "$OUTFIT_PICKER_LAN_ADDRESS" ] || OUTFIT_PICKER_LAN_ADDRESS="$(_outfit_lan_address)"
  [ -n "$OUTFIT_PICKER_LAN_ADDRESS" ] \
    || log "  WARNING: no ${OUTFIT_PICKER_LAN_PREFIX}x address on this machine — the app will not be on the LAN."
  [ -s "$OUTFIT_PICKER_LLM_KEY" ] \
    || log "  WARNING: ${OUTFIT_PICKER_LLM_KEY} is missing — the stylist is off. Run provision/local-ai-setup.sh, then this again."
  [ -s "$OUTFIT_PICKER_DRIVE_KEY" ] \
    || log "  WARNING: ${OUTFIT_PICKER_DRIVE_KEY} is missing — nothing arrives from Google Drive."

  mkdir -p "$OUTFIT_PICKER_DIR"
  chmod 700 "$OUTFIT_PICKER_DIR"

  commit="$(_outfit_checkout)" || return 1
  OUTFIT_PICKER_IMAGE="${OUTFIT_PICKER_IMAGE_REPO}:${commit:0:12}"
  if ! docker image inspect "$OUTFIT_PICKER_IMAGE" >/dev/null 2>&1; then
    log "  building ${OUTFIT_PICKER_IMAGE}"
    if ! docker build -q --target runtime -t "$OUTFIT_PICKER_IMAGE" "${OUTFIT_PICKER_DIR}/src" >/dev/null; then
      log "  WARNING: the image build failed. Nothing was changed."
      return 1
    fi
  fi

  _outfit_stop_old || return 1
  _outfit_adopt_data || return 1

  if ! grep -qsF "image: ${OUTFIT_PICKER_IMAGE}" "${OUTFIT_PICKER_DIR}/compose.yaml"; then
    _outfit_keep_database || return 1
  fi
  rc=0; _outfit_write_compose || rc=$?
  case $rc in 0) changed=1 ;; 1) ;; *) return 1 ;; esac
  if [ "$(cat /etc/systemd/system/outfit-picker.service 2>/dev/null)" != "$(_outfit_service_unit)" ]; then
    _outfit_install_unit outfit-picker.service "$(_outfit_service_unit)" || return 1
    $SUDO systemctl daemon-reload
    changed=1
  fi
  $SUDO systemctl enable outfit-picker.service >/dev/null 2>&1 || true

  if [ "$changed" -eq 1 ] || ! systemctl is-active --quiet outfit-picker.service; then
    log "  (re)starting outfit-picker.service"
    # restart, not start: RemainAfterExit keeps a oneshot "active" after the
    # container is gone, and start would then do nothing.
    if ! $SUDO systemctl restart outfit-picker.service; then
      log "  WARNING: outfit-picker.service failed — check 'journalctl -u outfit-picker' and"
      log "           'docker logs ${OUTFIT_PICKER_PROJECT}-app-1'. docs/outfit-picker.md says how to go back."
      return 1
    fi
  fi
  if ! _outfit_wait_ready; then
    log "  WARNING: the outfit picker did not answer on ${OUTFIT_PICKER_URL}/healthz."
    return 1
  fi
  log "  outfit picker ready on ${OUTFIT_PICKER_URL} (${OUTFIT_PICKER_IMAGE})"
  [ -z "$OUTFIT_PICKER_LAN_ADDRESS" ] || log "  on home Wi-Fi: http://${OUTFIT_PICKER_LAN_ADDRESS}:${OUTFIT_PICKER_PORT}"
  _outfit_tailscale_serve || true
  _outfit_prune_images
}

# This machine's address on the wired lab network, or nothing.
_outfit_lan_address() {
  ip -4 -o addr show scope global 2>/dev/null \
    | awk -v p="$OUTFIT_PICKER_LAN_PREFIX" '{split($4, a, "/"); if (index(a[1], p) == 1) {print a[1]; exit}}'
}

# This machine's tailnet name, without the final dot, or nothing.
_outfit_tailnet_name() {
  { tailscale status --json 2>/dev/null || true; } | jq -r '.Self.DNSName // "" | rtrimstr(".")' 2>/dev/null || true
}

# _outfit_checkout
#
# Clones the app repo if needed, moves it to the pinned ref and prints the
# commit hash. gh first (a private repo), plain git otherwise.
_outfit_checkout() {
  local src="${OUTFIT_PICKER_DIR}/src"
  local -x GIT_TERMINAL_PROMPT=0   # without credentials: fail fast, no prompt

  if [ ! -d "$src/.git" ]; then
    if [ -e "$src" ]; then
      log "  WARNING: ${src} exists but is not a git repo — leaving it alone." >&2
      return 1
    fi
    log "  cloning ${OUTFIT_PICKER_REPO}" >&2
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      gh repo clone "$OUTFIT_PICKER_REPO" "$src" -- -q >&2 || true
    else
      git clone -q "$OUTFIT_PICKER_REPO_URL" "$src" >&2 || true
    fi
    if [ ! -d "$src/.git" ]; then
      log "  WARNING: could not clone ${OUTFIT_PICKER_REPO} — run 'gh auth login' and re-run." >&2
      return 1
    fi
  fi
  if ! git -C "$src" cat-file -e "${OUTFIT_PICKER_REF}^{commit}" 2>/dev/null; then
    log "  fetching ${OUTFIT_PICKER_REPO}" >&2
    git -C "$src" fetch -q --tags origin >&2 || log "  WARNING: git fetch failed; using what is cloned." >&2
  fi
  if ! git -C "$src" checkout -q -f --detach "$OUTFIT_PICKER_REF" >&2; then
    log "  WARNING: ref ${OUTFIT_PICKER_REF} is not in ${OUTFIT_PICKER_REPO}." >&2
    return 1
  fi
  git -C "$src" clean -qfd >&2 || true
  git -C "$src" rev-parse HEAD
}

# Stop a copy started from a checkout with `make up`, if it holds the live port.
# One on another port is somebody's test and stays up.
_outfit_stop_old() {
  local id
  for id in $(docker ps -q --filter "label=com.docker.compose.project=${OUTFIT_PICKER_OLD_PROJECT}"); do
    if docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$id" \
        | grep -x "OUTFIT_PORT=${OUTFIT_PICKER_PORT}" >/dev/null; then
      log "  stopping the copy that ran from a checkout"
      # Removed, not only stopped: it would come back when Docker restarts.
      docker stop "$id" >/dev/null && docker rm "$id" >/dev/null || return 1
    fi
  done
}

# _outfit_adopt_data
#
# The first time only, copy the wardrobe of the copy that ran from a checkout.
# The original is left where it is. The copy gets its final name at the end, so
# an interrupted one is never taken for the real data.
_outfit_adopt_data() {
  local part="${OUTFIT_PICKER_DATA}.part"
  [ ! -e "${OUTFIT_PICKER_DATA}/outfit.db" ] || return 0
  if [ ! -s "${OUTFIT_PICKER_OLD_DATA}/outfit.db" ]; then
    mkdir -p "$OUTFIT_PICKER_DATA"
    return 0
  fi
  log "  copying the wardrobe from ${OUTFIT_PICKER_OLD_DATA} (the original stays there)"
  rm -rf "$part"
  mkdir -p "${part}/images"
  if ! _outfit_copy_database "${OUTFIT_PICKER_OLD_DATA}/outfit.db" "${part}/outfit.db" \
    || { [ -d "${OUTFIT_PICKER_OLD_DATA}/images" ] \
         && ! cp -a "${OUTFIT_PICKER_OLD_DATA}/images/." "${part}/images/"; }; then
    log "  WARNING: copying the wardrobe failed. The original is untouched; docs/outfit-picker.md says how to go back."
    return 1
  fi
  # Only ever an empty folder here; rmdir refuses anything else.
  if [ -d "$OUTFIT_PICKER_DATA" ] && ! rmdir "$OUTFIT_PICKER_DATA"; then
    log "  WARNING: ${OUTFIT_PICKER_DATA} has files but no outfit.db — leaving it alone."
    return 1
  fi
  mv "$part" "$OUTFIT_PICKER_DATA"
}

# A new build may change the database's layout. Keep the last five from before.
_outfit_keep_database() {
  local keep="${OUTFIT_PICKER_DIR}/before-update"
  [ -s "${OUTFIT_PICKER_DATA}/outfit.db" ] || return 0
  mkdir -p "$keep"
  if ! _outfit_copy_database "${OUTFIT_PICKER_DATA}/outfit.db" "${keep}/outfit-$(date +%Y%m%d-%H%M%S).db"; then
    log "  WARNING: could not copy the database before the update — stopping here."
    return 1
  fi
  find "$keep" -maxdepth 1 -name 'outfit-*.db' | sort | head -n -5 | xargs -r rm -f
}

# _outfit_copy_database <from> <to>: SQLite's own backup, checked. A plain copy of
# a database in use can be torn.
_outfit_copy_database() {
  python3 - "$1" "$2" <<'PY'
import os, sqlite3, sys
source, target = sys.argv[1:]
src, dst = sqlite3.connect(source), sqlite3.connect(target)
src.backup(dst)
result = dst.execute("PRAGMA integrity_check").fetchone()[0]
dst.close(); src.close()
if result != "ok":
    os.remove(target)
    sys.exit("the copy of the database is damaged: " + result)
os.chmod(target, 0o600)
PY
}

# 0 changed, 1 unchanged.
_outfit_write_compose() {
  local path="${OUTFIT_PICKER_DIR}/compose.yaml" new
  new="$(_outfit_compose)"
  [ "$(cat "$path" 2>/dev/null)" != "$new" ] || return 1
  printf '%s\n' "$new" >"${path}.new" && mv "${path}.new" "$path"
}

_outfit_compose() {
  local tz llm=/dev/null drive=/dev/null
  tz="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
  # An empty file is how the app knows there is no key.
  [ ! -s "$OUTFIT_PICKER_LLM_KEY" ] || llm="$OUTFIT_PICKER_LLM_KEY"
  [ ! -s "$OUTFIT_PICKER_DRIVE_KEY" ] || drive="$OUTFIT_PICKER_DRIVE_KEY"
  cat <<EOF
# Managed by dev-environment/provision/lib/outfit-picker.sh — do not edit by hand.
name: ${OUTFIT_PICKER_PROJECT}

services:
  app:
    image: ${OUTFIT_PICKER_IMAGE}
    # Built on this host from the pinned ref; there is nothing to pull.
    pull_policy: never
    command: ["serve"]
    user: "$(id -u):$(id -g)"
    network_mode: host
    environment:
      OUTFIT_HOST: 127.0.0.1
      OUTFIT_PORT: "${OUTFIT_PICKER_PORT}"
      OUTFIT_DATA_DIR: /data
      OUTFIT_LAN_ADDRESS: "${OUTFIT_PICKER_LAN_ADDRESS}"
      OUTFIT_ALLOWED_NETWORKS: "${OUTFIT_PICKER_NETWORKS}"
      # The name tailscale serve passes on, and the name on the LAN.
      OUTFIT_ALLOWED_HOSTS: "$(_outfit_tailnet_name),${OUTFIT_PICKER_LAN_NAME}"
      TZ: "${tz:-America/Denver}"
      OUTFIT_DRIVE_KEY_FILE: /run/outfit/drive-key.json
      OUTFIT_LLM_KEY_FILE: /run/outfit/llm.key
      OUTFIT_LLM_URL: http://127.0.0.1:4000/v1
      OUTFIT_LLM_MODEL: "${OUTFIT_PICKER_MODEL}"
    volumes:
      - ${OUTFIT_PICKER_DATA}:/data
      - {type: bind, source: "${drive}", target: /run/outfit/drive-key.json, read_only: true, bind: {create_host_path: false}}
      - {type: bind, source: "${llm}", target: /run/outfit/llm.key, read_only: true, bind: {create_host_path: false}}
    restart: unless-stopped
    init: true
    stop_grace_period: 20s
    healthcheck:
      test: ["CMD", "outfit-healthcheck"]
      interval: 5m
      timeout: 10s
      start_period: 30s
      start_interval: 5s
      retries: 2
    # Low CPU weight: under contention the agents on this box win. One core at most.
    cpu_shares: 256
    deploy:
      resources:
        limits:
          cpus: "1.0"
          memory: 512M
EOF
}

_outfit_service_unit() {
  cat <<EOF
# Managed by dev-environment/provision/lib/outfit-picker.sh — do not edit by hand.
[Unit]
Description=Outfit picker (port ${OUTFIT_PICKER_PORT}, tailnet HTTPS on :${OUTFIT_PICKER_HTTPS_PORT})
Requires=docker.service
After=docker.service network-online.target litellm.service
Wants=network-online.target litellm.service

[Service]
Type=oneshot
RemainAfterExit=yes
User=${USER}
WorkingDirectory=${OUTFIT_PICKER_DIR}
# --wait returns once the healthcheck passes, so "active" means the app answers.
ExecStart=/usr/bin/docker compose up -d --wait --remove-orphans
ExecStop=/usr/bin/docker compose down
TimeoutStartSec=300
# The app stops when its LAN address is not there yet, as it can be at boot.
Restart=on-failure
RestartSec=20

[Install]
WantedBy=multi-user.target
EOF
}

_outfit_wait_ready() {
  local _
  for _ in $(seq 1 30); do
    if curl -fsS -m 5 "${OUTFIT_PICKER_URL}/healthz" >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# _outfit_tailscale_serve
#
# Same contract as _tutor_tailscale_serve in lib/spanish-tutor.sh: tailnet only,
# and it refuses to go on when Funnel is on for the port.
_outfit_tailscale_serve() {
  local want="$OUTFIT_PICKER_URL" have status port=":${OUTFIT_PICKER_HTTPS_PORT}"
  if ! status="$(tailscale serve status --json 2>/dev/null)"; then
    log "  WARNING: 'tailscale serve status' failed — the app is not on the tailnet."
    return 1
  fi
  if jq -e --arg p "$port" '(.AllowFunnel // {}) | to_entries | any(.[]; (.key | endswith($p)) and .value == true)' \
      <<<"$status" >/dev/null; then
    log "  ERROR: Funnel is on for ${port}, so the wardrobe would be public."
    log "         Turn it off with 'sudo tailscale funnel --https=${OUTFIT_PICKER_HTTPS_PORT} off', then re-run."
    return 1
  fi
  have="$(jq -r --arg p "$port" \
    '[(.Web // {}) | to_entries[] | select(.key | endswith($p)) | .value.Handlers["/"].Proxy] | first // ""' <<<"$status")"
  if [ "$have" != "$want" ]; then
    if [ -n "$have" ]; then
      log "  WARNING: ${port} already serves ${have} — leaving it alone. Set OUTFIT_PICKER_HTTPS_PORT to a free port."
      return 1
    fi
    if ! timeout 60 $SUDO tailscale serve --bg --https="$OUTFIT_PICKER_HTTPS_PORT" "$want" >/dev/null 2>&1; then
      log "  WARNING: 'tailscale serve' failed — the app is not on the tailnet."
      return 1
    fi
  fi
  log "  on the tailnet: https://$(_outfit_tailnet_name)${port}"
}

# Remove older builds. Only the commit tags this lib makes (12 hex characters).
_outfit_prune_images() {
  local tag
  docker image ls "$OUTFIT_PICKER_IMAGE_REPO" --format '{{.Tag}}' | while read -r tag; do
    [[ "$tag" =~ ^[0-9a-f]{12}$ ]] || continue
    [ "${OUTFIT_PICKER_IMAGE_REPO}:${tag}" = "$OUTFIT_PICKER_IMAGE" ] && continue
    docker image rm "${OUTFIT_PICKER_IMAGE_REPO}:${tag}" >/dev/null 2>&1 \
      && log "  removed old image ${OUTFIT_PICKER_IMAGE_REPO}:${tag}"
  done
  return 0
}

# install_outfit_picker_backup
#
# Idempotent. Returns non-zero when a repository could not be prepared.
install_outfit_picker_backup() {
  local password="${OUTFIT_PICKER_SECRETS_DIR}/restic-password" tmp

  if ! command -v docker >/dev/null 2>&1; then
    log "  WARNING: docker is not installed — skipping the outfit picker's backups."
    return 1
  fi
  if [ ! -s "${OUTFIT_PICKER_DATA}/outfit.db" ]; then
    # On a new machine, restore first: a password made here would not open the
    # existing backups (docs/outfit-picker.md).
    log "  no ${OUTFIT_PICKER_DATA}/outfit.db — skipping the outfit picker's backups."
    return 1
  fi
  mkdir -p "$OUTFIT_PICKER_DIR" "$OUTFIT_PICKER_SECRETS_DIR"
  chmod 700 "$OUTFIT_PICKER_DIR" "$OUTFIT_PICKER_SECRETS_DIR"
  if [ ! -s "$password" ]; then
    (umask 077; head -c 32 /dev/urandom | base64 | tr -d '\n' >"$password")
    log "  NEW backup password in ${password}"
    log "  SAVE A COPY IN YOUR PASSWORD MANAGER: without it the backups cannot be opened."
  fi
  [ ! -e "${OUTFIT_PICKER_SECRETS_DIR}/r2.env" ] || chmod 600 "${OUTFIT_PICKER_SECRETS_DIR}/r2.env"

  tmp="$(mktemp)"
  _outfit_backup_script >"$tmp"
  install -m 755 "$tmp" "${OUTFIT_PICKER_DIR}/backup"
  rm -f "$tmp"

  _outfit_install_unit outfit-picker-backup.service "$(_outfit_backup_unit)"
  _outfit_install_unit outfit-picker-backup.timer "$(_outfit_backup_timer)"
  $SUDO systemctl daemon-reload
  $SUDO systemctl enable --now outfit-picker-backup.timer >/dev/null 2>&1 || true

  "${OUTFIT_PICKER_DIR}/backup" init
}

_outfit_install_unit() {
  printf '%s\n' "$2" | $SUDO tee "/etc/systemd/system/$1" >/dev/null
  $SUDO chmod 644 "/etc/systemd/system/$1"
}

_outfit_backup_unit() {
  cat <<EOF
# Managed by dev-environment/provision/lib/outfit-picker.sh — do not edit by hand.
[Unit]
Description=Back up the outfit picker to the NAS and Cloudflare R2
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=${USER}
ExecStart=${OUTFIT_PICKER_DIR}/backup run
TimeoutStartSec=3600
EOF
}

_outfit_backup_timer() {
  cat <<EOF
# Managed by dev-environment/provision/lib/outfit-picker.sh — do not edit by hand.
[Unit]
Description=Nightly backup of the outfit picker

[Timer]
OnCalendar=${OUTFIT_PICKER_BACKUP_AT}
# A box that was off at that time takes the backup when it comes back.
Persistent=true

[Install]
WantedBy=timers.target
EOF
}

_outfit_backup_script() {
  cat <<EOF
#!/usr/bin/env bash
# Generated by dev-environment/provision/lib/outfit-picker.sh — do not edit by hand.
#
#   backup run                     back up to every repository (the nightly timer)
#   backup init                    create a repository that does not exist yet
#   backup restic nas|r2 <args>    any restic command, such as "snapshots"
#
# OUT=<folder> gives restic a place to restore to, as /out.
set -euo pipefail

data="${OUTFIT_PICKER_DATA}"
stage="${OUTFIT_PICKER_DIR}/stage"
cache="${OUTFIT_PICKER_DIR}/cache"
secrets="${OUTFIT_PICKER_SECRETS_DIR}"
nas_mount="${OUTFIT_PICKER_NAS_MOUNT}"
nas_repo="${OUTFIT_PICKER_NAS_REPO}"
image="${OUTFIT_PICKER_RESTIC_IMAGE}"
EOF
  cat <<'BACKUP'
r2_env="${secrets}/r2.env"

# restic in a container, as this user. It sees the app's files read-only.
restic() {
  local repo="$1"; shift
  local args=(--rm --user "$(id -u):$(id -g)" --hostname outfit-picker
    -e RESTIC_PASSWORD_FILE=/password -e RESTIC_CACHE_DIR=/cache
    -v "${secrets}/restic-password:/password:ro" -v "${cache}:/cache"
    -v "${stage}:/backup/db:ro" -v "${data}/images:/backup/images:ro")
  [ -z "${OUT:-}" ] || args+=(-v "$(realpath "$OUT"):/out")
  case "$repo" in
    nas)
      # An unmounted share is an empty local folder. Never write a backup there.
      ls "$nas_mount" >/dev/null 2>&1 || true
      if ! findmnt -rn -t nfs,nfs4 "$nas_mount" >/dev/null; then
        echo "nas: ${nas_mount} is not mounted" >&2
        return 1
      fi
      mkdir -p "$nas_repo"
      args+=(-v "${nas_repo}:/repo" -e RESTIC_REPOSITORY=/repo --network none)
      ;;
    r2)
      local R2_ACCOUNT_ID="" R2_BUCKET="" R2_ENDPOINT=""
      R2_ACCOUNT_ID="$(sed -n 's/^R2_ACCOUNT_ID=//p' "$r2_env")"
      R2_BUCKET="$(sed -n 's/^R2_BUCKET=//p' "$r2_env")"
      R2_ENDPOINT="$(sed -n 's/^R2_ENDPOINT=//p' "$r2_env")"
      # The keys reach the container from the file, never on a command line.
      args+=(--env-file "$r2_env" -e AWS_DEFAULT_REGION=auto --network "${R2_NETWORK:-bridge}"
        -e "RESTIC_REPOSITORY=s3:${R2_ENDPOINT:-https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com}/${R2_BUCKET}/outfit-picker")
      ;;
    *) echo "unknown repository: $repo (nas or r2)" >&2; return 2 ;;
  esac
  docker run "${args[@]}" "$image" "$@"
}

repos=(nas)
if [ -s "$r2_env" ]; then repos+=(r2); else echo "r2: not set up (${r2_env} is missing)"; fi
mkdir -p "$stage" "$cache" "${data}/images"
chmod 700 "$stage" "$cache"
failed=0

case "${1:-}" in
  init)
    for repo in "${repos[@]}"; do
      if restic "$repo" cat config >/dev/null 2>&1; then
        echo "$repo: ready"
      elif restic "$repo" init; then
        echo "$repo: created"
      else
        echo "$repo: FAILED, not ready" >&2; failed=1
      fi
    done
    ;;
  run)
    # The database first: every picture it names is then already on disk.
    python3 - "${data}/outfit.db" "${stage}/outfit.db" <<'PY'
import os, sqlite3, sys
source, target = sys.argv[1:]
if not os.path.exists(source):
    sys.exit("no database at " + source)
part = target + ".part"
if os.path.exists(part):
    os.remove(part)
src, dst = sqlite3.connect(source), sqlite3.connect(part)
src.backup(dst)
result = dst.execute("PRAGMA integrity_check").fetchone()[0]
dst.close(); src.close()
if result != "ok":
    sys.exit("the copy of the database is damaged: " + result)
os.chmod(part, 0o600)
os.replace(part, target)
PY
    for repo in "${repos[@]}"; do
      # One failing repository must not stop the other. A repository is never
      # created here: one that has vanished is a failure to look at.
      if restic "$repo" backup /backup --exclude '/backup/images/tile-*' --exclude '/backup/images/view-*' \
        && restic "$repo" forget --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --prune --quiet \
        && restic "$repo" check --quiet; then
        echo "$repo: backed up"
      else
        echo "$repo: FAILED" >&2; failed=1
      fi
    done
    ;;
  restic) shift; restic "$@"; exit ;;
  *) sed -n '4,8p' "$0" >&2; exit 2 ;;
esac
exit "$failed"
BACKUP
}
