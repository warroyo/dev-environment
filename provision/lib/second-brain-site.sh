#!/usr/bin/env bash
# The second-brain site: the Obsidian vault (github.com/warroyo/second-brain)
# as a read-only website on the tailnet, so it can be read from the phone
# without Obsidian or a git client (docs/second-brain-site.md).
#
#   install_second_brain_site   writes the deploy key, the compose file, the
#                               Quartz config and the systemd unit, (re)starts
#                               the service and publishes it with
#                               `tailscale serve`
#
# Expects the caller to have defined `log` and `$SUDO`, same as
# lib/spanish-tutor.sh.
#
# SHAPE
#
# Two containers in one compose project, both from public images, so nothing
# is built here:
#
#   sync     alpine/git. Clones the vault into the `vault` volume once, then
#            fetches every SECOND_BRAIN_SITE_PULL_EVERY seconds and resets to
#            origin when it moved. The clone is a read-only mirror: a reset
#            never loses work, and a force-push upstream is followed rather
#            than wedging a `pull --ff-only`.
#   quartz   ghcr.io/jackyzha0/quartz, the official image, running
#            `npx quartz build --serve` on the clone. It watches the content
#            folder and rebuilds what changed in well under a second, so a
#            note pushed from a Mac is on the site within one fetch interval.
#
# The pull happens inside the stack rather than from a host timer so the stack
# needs nothing from the host beyond Docker, a deploy key and a port: it moves
# to another machine as it is. It also means the site never reads
# ~/second-brain, Claude's working copy, so half-written notes stay off it.
#
# Quartz's server listens on every interface, so the stack uses a bridge
# network and publishes only 127.0.0.1:${SECOND_BRAIN_SITE_PORT}. The hot-reload
# WebSocket (3001) is not published; pages just do not live-reload.
#
#   ~/.local/share/second-brain-site/compose.yaml          generated
#   ~/.local/share/second-brain-site/sync                  generated: the sync loop
#   ~/.local/share/second-brain-site/config/quartz.config.yaml   generated
#   ~/.local/share/second-brain-site/site/index.md         generated: the home page
#   ~/.secrets/second-brain-site/deploy_key{,.pub}         made once, read-only on GitHub
#   ~/.secrets/second-brain-site/known_hosts               GitHub's SSH host keys
#
# HOME PAGE
#
# The vault has no index.md, and Quartz makes no page for the content root, so
# `/` would 404. The sync loop copies site/index.md into the clone, untracked
# and listed in .git/info/exclude. If the vault ever gets an index.md of its
# own, that one wins and the generated one is left out.
#
# CREDENTIAL
#
# An ed25519 deploy key, read-only, on warroyo/second-brain only. It is made
# and registered with `gh repo deploy-key add` the first time, so it needs
# `gh auth login`. known_hosts comes from GitHub's meta API over TLS, so the
# sync container checks the host key strictly instead of trusting on first use.
#
# TAILNET
#
# `tailscale serve --bg --https=443 http://127.0.0.1:8098` gives
# https://<this host>.<tailnet>.ts.net/ to tailnet members only. Never
# `tailscale funnel`: the vault holds client-lab notes and the site has no
# login of its own, so the tailnet is the only access control.
#
# DATES
#
# The Quartz image has no git binary, so notes get no git dates: "created" comes
# from frontmatter, "modified" from the file's mtime in the clone, which is when
# the sync last changed it.

# Bump to move to a new Quartz release, then re-run
# provision/second-brain-site-setup.sh.
SECOND_BRAIN_SITE_QUARTZ_IMAGE="${SECOND_BRAIN_SITE_QUARTZ_IMAGE:-ghcr.io/jackyzha0/quartz:5.4.2}"
SECOND_BRAIN_SITE_GIT_IMAGE="${SECOND_BRAIN_SITE_GIT_IMAGE:-alpine/git:v2.54.1}"
SECOND_BRAIN_SITE_REPO="${SECOND_BRAIN_SITE_REPO:-warroyo/second-brain}"
SECOND_BRAIN_SITE_DIR="${SECOND_BRAIN_SITE_DIR:-$HOME/.local/share/second-brain-site}"
SECOND_BRAIN_SITE_SECRETS_DIR="${SECOND_BRAIN_SITE_SECRETS_DIR:-$HOME/.secrets/second-brain-site}"
SECOND_BRAIN_SITE_KEY="${SECOND_BRAIN_SITE_SECRETS_DIR}/deploy_key"
SECOND_BRAIN_SITE_PORT=8098
SECOND_BRAIN_SITE_HTTPS_PORT=443
SECOND_BRAIN_SITE_URL="http://127.0.0.1:${SECOND_BRAIN_SITE_PORT}"
# Seconds between fetches. A Mac's Obsidian Git push shows up within this.
SECOND_BRAIN_SITE_PULL_EVERY="${SECOND_BRAIN_SITE_PULL_EVERY:-120}"
SECOND_BRAIN_SITE_TITLE="${SECOND_BRAIN_SITE_TITLE:-Second brain}"

# install_second_brain_site
#
# Idempotent. Rewrites the generated files every run, restarts the service only
# when one of them or the unit changed. Returns non-zero if it does not come up.
install_second_brain_site() {
  local changed=0 f rc gen path mode

  if ! command -v docker >/dev/null 2>&1; then
    log "  WARNING: docker is not installed — skipping the second-brain site."
    return 1
  fi

  mkdir -p "$SECOND_BRAIN_SITE_DIR/config" "$SECOND_BRAIN_SITE_DIR/site" "$SECOND_BRAIN_SITE_SECRETS_DIR"
  chmod 700 "$HOME/.secrets" "$SECOND_BRAIN_SITE_SECRETS_DIR"

  _sbs_deploy_key || return 1
  rc=0
  _sbs_write_if_changed "${SECOND_BRAIN_SITE_SECRETS_DIR}/known_hosts" _sbs_known_hosts 644 || rc=$?
  case $rc in
    0) changed=1 ;;
    1) ;;
    *) log "  WARNING: could not fetch GitHub's SSH host keys — skipping the second-brain site."; return 1 ;;
  esac

  for f in compose:compose.yaml:644 sync:sync:755 config:config/quartz.config.yaml:644 index:site/index.md:644; do
    IFS=: read -r gen path mode <<<"$f"
    rc=0
    _sbs_write_if_changed "${SECOND_BRAIN_SITE_DIR}/${path}" "_sbs_${gen}" "$mode" || rc=$?
    case $rc in
      0) changed=1 ;;
      1) ;;
      *) log "  WARNING: could not generate ${path} — skipping the second-brain site."; return 1 ;;
    esac
  done

  rc=0
  _sbs_install_unit second-brain-site.service "$(_sbs_service_unit)" || rc=$?
  case $rc in
    0) changed=1 ;;
    1) ;;
    *) return 1 ;;
  esac
  $SUDO systemctl enable second-brain-site.service >/dev/null 2>&1 || true

  if [ "$changed" -eq 1 ] || ! systemctl is-active --quiet second-brain-site.service; then
    log "  (re)starting second-brain-site.service"
    # restart, not start: RemainAfterExit keeps a oneshot "active" after the
    # containers are gone, and start would then do nothing.
    if ! $SUDO systemctl restart second-brain-site.service; then
      log "  WARNING: second-brain-site.service failed — check 'journalctl -u second-brain-site' and"
      log "           'docker compose -p second-brain-site logs'."
      return 1
    fi
  fi

  if ! _sbs_wait_ready; then
    log "  WARNING: the site did not answer on ${SECOND_BRAIN_SITE_URL}/."
    return 1
  fi
  log "  second-brain site ready on ${SECOND_BRAIN_SITE_URL} (${SECOND_BRAIN_SITE_QUARTZ_IMAGE})"
  _sbs_tailscale_serve || true
}

# _sbs_deploy_key
#
# Makes the deploy key if it is missing and registers it on the repo, read-only,
# unless GitHub already has it. Matching is on the key itself, not the title.
_sbs_deploy_key() {
  local pub
  if [ ! -s "$SECOND_BRAIN_SITE_KEY" ]; then
    log "  making a deploy key for ${SECOND_BRAIN_SITE_REPO}"
    ssh-keygen -q -t ed25519 -N "" -C "second-brain-site@$(hostname -s)" -f "$SECOND_BRAIN_SITE_KEY"
  fi
  chmod 600 "$SECOND_BRAIN_SITE_KEY"
  pub="$(awk '{print $2}' "${SECOND_BRAIN_SITE_KEY}.pub")"

  if ! command -v gh >/dev/null 2>&1 || ! gh auth status >/dev/null 2>&1; then
    log "  WARNING: gh is not logged in — cannot check or register the deploy key."
    log "           Run 'gh auth login' and re-run, or add ${SECOND_BRAIN_SITE_KEY}.pub to"
    log "           ${SECOND_BRAIN_SITE_REPO} as a read-only deploy key by hand."
    return 1
  fi
  if gh repo deploy-key list -R "$SECOND_BRAIN_SITE_REPO" --json key -q '.[].key' 2>/dev/null \
       | awk '{print $2}' | grep -qxF "$pub"; then
    return 0
  fi
  # Read-only: no --allow-write.
  if gh repo deploy-key add "${SECOND_BRAIN_SITE_KEY}.pub" -R "$SECOND_BRAIN_SITE_REPO" \
       -t "second-brain-site@$(hostname -s)" >/dev/null; then
    log "  registered the deploy key on ${SECOND_BRAIN_SITE_REPO} (read-only)"
    return 0
  fi
  log "  WARNING: could not register the deploy key on ${SECOND_BRAIN_SITE_REPO}."
  return 1
}

# _sbs_write_if_changed <path> <generator> <mode>
#
# Same contract as lib/spanish-tutor.sh: 0 changed, 1 unchanged, 2 generator failed.
_sbs_write_if_changed() {
  local path="$1" gen="$2" mode="$3" tmp
  tmp="$(umask 077; mktemp)"
  if ! "$gen" >"$tmp" || [ ! -s "$tmp" ]; then
    rm -f "$tmp"
    return 2
  fi
  if cmp -s "$tmp" "$path" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi
  chmod "$mode" "$tmp"
  mv "$tmp" "$path"
  return 0
}

# _sbs_install_unit <name> <content>
#
# Returns 0 if the unit changed (and reloads systemd), 1 if it was current,
# 2 if the content is empty (a generator failed).
_sbs_install_unit() {
  local name="$1" path="/etc/systemd/system/$1" tmp
  if [ -z "$2" ]; then
    log "  WARNING: generated an empty ${name} — not installing it."
    return 2
  fi
  tmp="$(mktemp)"
  printf '%s\n' "$2" >"$tmp"
  if $SUDO cmp -s "$tmp" "$path" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi
  $SUDO cp "$tmp" "$path"
  $SUDO chmod 644 "$path"
  $SUDO systemctl daemon-reload
  rm -f "$tmp"
  log "  wrote ${name}"
  return 0
}

# _sbs_known_hosts
#
# GitHub's SSH host keys from its meta API (HTTPS, so authenticated by TLS).
_sbs_known_hosts() {
  curl -fsS -m 20 https://api.github.com/meta | jq -er '.ssh_keys[] | "github.com " + .'
}

_sbs_compose() {
  cat <<EOF
# Managed by dev-environment/provision/lib/second-brain-site.sh — do not edit by hand.
name: second-brain-site

services:
  sync:
    image: ${SECOND_BRAIN_SITE_GIT_IMAGE}
    entrypoint: ["/sync"]
    environment:
      REPO: git@github.com:${SECOND_BRAIN_SITE_REPO}.git
      PULL_EVERY: "${SECOND_BRAIN_SITE_PULL_EVERY}"
    volumes:
      - vault:/vault
      - ./sync:/sync:ro
      - ./site:/site:ro
      - ${SECOND_BRAIN_SITE_SECRETS_DIR}:/keys:ro
    restart: unless-stopped
    init: true
    healthcheck:
      test: ["CMD", "test", "-f", "/vault/repo/index.md"]
      interval: 1m
      start_period: 2m
      start_interval: 2s
    cpu_shares: 128
    deploy:
      resources:
        limits:
          cpus: "0.5"
          memory: 128M

  quartz:
    image: ${SECOND_BRAIN_SITE_QUARTZ_IMAGE}
    command: ["npx", "quartz", "build", "--serve", "-d", "/vault/repo", "--port", "8080"]
    environment:
      QUARTZ_CONFIG_PATH: /config/quartz.config.yaml
    volumes:
      - vault:/vault:ro
      - ./config:/config:ro
    ports:
      # Loopback only; tailscale serve publishes it to the tailnet.
      - "127.0.0.1:${SECOND_BRAIN_SITE_PORT}:8080"
    depends_on:
      sync:
        condition: service_healthy
    restart: unless-stopped
    init: true
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:8080/').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
      interval: 5m
      timeout: 10s
      start_period: 3m
      start_interval: 5s
      retries: 2
    # Low CPU weight: under contention the agents on this box win. One core at most.
    cpu_shares: 256
    deploy:
      resources:
        limits:
          cpus: "1.0"
          memory: 1G

volumes:
  vault:
EOF
}

# _sbs_sync
#
# The sync container's loop. See SHAPE and HOME PAGE in the header.
_sbs_sync() {
  cat <<'SYNC'
#!/bin/sh
# Generated by dev-environment/provision/lib/second-brain-site.sh — do not edit by hand.
# Keeps /vault/repo a read-only mirror of the vault and puts the site's home
# page in it when the vault has none.
set -u
dir=/vault/repo
export GIT_SSH_COMMAND="ssh -i /keys/deploy_key -o IdentitiesOnly=yes -o UserKnownHostsFile=/keys/known_hosts -o StrictHostKeyChecking=yes"

until [ -d "$dir/.git" ]; do
  rm -rf "$dir"
  git clone -q "$REPO" "$dir" && break
  echo "clone failed; retrying in ${PULL_EVERY}s"
  sleep "$PULL_EVERY"
done
grep -qxF /index.md "$dir/.git/info/exclude" 2>/dev/null || echo /index.md >>"$dir/.git/info/exclude"

while :; do
  if git -C "$dir" fetch -q origin; then
    if [ "$(git -C "$dir" rev-parse HEAD)" != "$(git -C "$dir" rev-parse origin/HEAD)" ]; then
      git -C "$dir" reset -q --hard origin/HEAD && echo "now at $(git -C "$dir" log -1 --format='%h %s')"
    fi
  else
    echo "fetch failed; keeping $(git -C "$dir" rev-parse --short HEAD)"
  fi
  if ! git -C "$dir" ls-files --error-unmatch index.md >/dev/null 2>&1 \
     && ! cmp -s /site/index.md "$dir/index.md"; then
    cp /site/index.md "$dir/index.md"
  fi
  sleep "$PULL_EVERY"
done
SYNC
}

# _sbs_config
#
# Extends Quartz's defaults; only what differs is here.
_sbs_config() {
  cat <<EOF
# Generated by dev-environment/provision/lib/second-brain-site.sh — do not edit by hand.
extends: default
configuration:
  pageTitle: ${SECOND_BRAIN_SITE_TITLE}
  analytics: null
  baseUrl: $(_sbs_host)
  ignorePatterns:
    - .git
    - .obsidian
    - .tools
    - .claude
    - CLAUDE.md
plugins:
  # Renders a preview image per page: costly on this CPU, and nothing shares links.
  - source: "@quartz-community/og-image"
    enabled: false
  - source: "@quartz-community/cname"
    enabled: false
  # Its links point at Quartz's GitHub and Discord.
  - source: "@quartz-community/footer"
    enabled: false
EOF
}

_sbs_index() {
  cat <<EOF
---
title: ${SECOND_BRAIN_SITE_TITLE}
---

The vault, read-only, synced from GitHub every few minutes. Search is in the sidebar.

- [Topics](topics/) — one summary per recurring subject
- [Notes](notes/) — everything else worth keeping
- [Dev log](entries/) — Claude Code session entries
- [Explainers](explainers/) — visual pages about complex work, kept current
- [RCAs](rcas/) — root cause analyses
- [Pitches](pitches/) — blog post briefs
- [Inbox](inbox/) — unsorted capture
EOF
}

# _sbs_host
#
# This machine's tailnet name, for Quartz's baseUrl (sitemap and RSS only).
_sbs_host() {
  local name
  name="$(tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' 2>/dev/null)"
  name="${name%.}"
  printf '%s\n' "${name:-localhost}"
}

_sbs_service_unit() {
  cat <<EOF
# Managed by dev-environment/provision/lib/second-brain-site.sh — do not edit by hand.
[Unit]
Description=Second-brain site (127.0.0.1:${SECOND_BRAIN_SITE_PORT}, tailnet HTTPS on :${SECOND_BRAIN_SITE_HTTPS_PORT})
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=${USER}
WorkingDirectory=${SECOND_BRAIN_SITE_DIR}
# --wait returns once both healthchecks pass, so "active" means the site answers.
ExecStart=/usr/bin/docker compose up -d --wait --remove-orphans
ExecStop=/usr/bin/docker compose down
TimeoutStartSec=600

[Install]
WantedBy=multi-user.target
EOF
}

_sbs_wait_ready() {
  local _
  for _ in $(seq 1 60); do
    if curl -fsS -m 5 "${SECOND_BRAIN_SITE_URL}/" >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# _sbs_tailscale_serve
#
# Publishes 127.0.0.1:8098 on the tailnet at https://<host>.<tailnet>.ts.net/.
# Same checks as lib/spanish-tutor.sh: idempotent, and refuses to go on when a
# Funnel is open on the port.
_sbs_tailscale_serve() {
  local want="$SECOND_BRAIN_SITE_URL" have status
  if ! command -v tailscale >/dev/null 2>&1; then
    log "  WARNING: tailscale is not installed — the site is only on 127.0.0.1."
    return 1
  fi
  if ! status="$(tailscale serve status --json 2>/dev/null)"; then
    log "  WARNING: 'tailscale serve status' failed (logged in to the tailnet?) — not publishing."
    return 1
  fi
  have="$(jq -r --arg p ":${SECOND_BRAIN_SITE_HTTPS_PORT}" \
    '[(.Web // {}) | to_entries[] | select(.key | endswith($p)) | .value.Handlers["/"].Proxy] | first // ""' \
    <<<"$status")"
  if jq -e --arg p ":${SECOND_BRAIN_SITE_HTTPS_PORT}" \
       '(.AllowFunnel // {}) | to_entries | any(.[]; (.key | endswith($p)) and .value == true)' \
       <<<"$status" >/dev/null; then
    log "  ERROR: Funnel is on for :${SECOND_BRAIN_SITE_HTTPS_PORT}, so the vault would be public."
    log "         Turn it off with 'sudo tailscale funnel --https=${SECOND_BRAIN_SITE_HTTPS_PORT} off', then re-run."
    return 1
  fi
  if [ "$have" = "$want" ]; then
    log "  tailscale serve already publishes ${want} on :${SECOND_BRAIN_SITE_HTTPS_PORT}"
    return 0
  fi
  [ -z "$have" ] || log "  :${SECOND_BRAIN_SITE_HTTPS_PORT} serves ${have} — replacing it with ${want}"
  if timeout 60 $SUDO tailscale serve --bg --https="$SECOND_BRAIN_SITE_HTTPS_PORT" "$want" >/dev/null 2>&1; then
    log "  tailscale serve now publishes ${want} on :${SECOND_BRAIN_SITE_HTTPS_PORT} (tailnet only)"
    return 0
  fi
  log "  WARNING: 'tailscale serve' failed — see 'tailscale serve status'."
  return 1
}
