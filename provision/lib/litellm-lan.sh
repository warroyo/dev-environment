#!/usr/bin/env bash
# The LAN door to LiteLLM: Caddy on this machine's wired lab address, passing
# only the model and MCP paths on to LiteLLM on 127.0.0.1:4000.
#
#   install_litellm_lan   writes the Caddyfile, the compose stack and the
#                         systemd unit, and starts it
#
# Source after lib/litellm.sh: it uses that file's helpers and LITELLM_URL.
# Expects `log` and `$SUDO`. See docs/ai-on-the-lan.md.
#
# WHY NOT LET LITELLM LISTEN ON THE LAN ITSELF
#
#   - LiteLLM takes one listen address. 0.0.0.0 would include tun0, the client
#     VPN; the LAN address alone would break every client on this box, which
#     all use 127.0.0.1:4000.
#   - The admin UI, the key API and /metrics (no login) share LiteLLM's port.
#     Here they get a 404.
#
# Caddy holds no keys and checks none. LiteLLM does that, one key per client.
#
# WHY A STACK OF ITS OWN
#
# Caddy exits when the LAN address does not exist yet, as it can at boot. Inside
# LiteLLM's stack that would fail `up --wait`, and litellm.service with it, so a
# late DHCP lease would take the models away from everything on this box.
#
# Plain HTTP: keys and prompts can be read by whoever can sniff the lab LAN.

LITELLM_LAN_IMAGE="${LITELLM_LAN_IMAGE:-caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0}"
LITELLM_LAN_DIR="${LITELLM_LAN_DIR:-$HOME/.local/share/litellm-lan}"
LITELLM_LAN_PROJECT="${LITELLM_LAN_PROJECT:-litellm-lan}"
LITELLM_LAN_PORT="${LITELLM_LAN_PORT:-4001}"
# This machine's address on the wired lab network. Empty: found in LAN_PREFIX.
LITELLM_LAN_PREFIX="${LITELLM_LAN_PREFIX:-10.10.2.}"
LITELLM_LAN_ADDRESS="${LITELLM_LAN_ADDRESS:-}"
# Who may connect, space separated.
LITELLM_LAN_NETWORKS="${LITELLM_LAN_NETWORKS:-10.10.2.0/24}"
# Exact paths, no wildcards: /v1/* would also publish LiteLLM's management
# routes under /v1 (mcp/server, agents, files and more).
LITELLM_LAN_PATHS="${LITELLM_LAN_PATHS:-/v1/models /v1/chat/completions /v1/responses /v1/embeddings /mcp /mcp/}"

# install_litellm_lan
#
# Idempotent. Restarts only when a generated file changed. Returns non-zero if
# there is no LAN address or the door does not come up.
install_litellm_lan() {
  local unit_path=/etc/systemd/system/litellm-lan.service tmp changed=0 rc f

  if ! command -v docker >/dev/null 2>&1; then
    log "  WARNING: docker is not installed — skipping the LAN door to LiteLLM."
    return 1
  fi
  [ -n "$LITELLM_LAN_ADDRESS" ] || LITELLM_LAN_ADDRESS="$(_litellm_lan_address)"
  if [ -z "$LITELLM_LAN_ADDRESS" ]; then
    log "  WARNING: no ${LITELLM_LAN_PREFIX}x address on this machine — LiteLLM stays on loopback only."
    return 1
  fi

  mkdir -p "$LITELLM_LAN_DIR"
  for f in Caddyfile:_litellm_lan_caddyfile compose.yaml:_litellm_lan_compose; do
    rc=0
    _litellm_write_if_changed "$LITELLM_LAN_DIR/${f%%:*}" "${f#*:}" || rc=$?
    case $rc in
      0) changed=1 ;;
      1) ;;
      *) log "  WARNING: could not generate ${f%%:*} — skipping the LAN door."; return 1 ;;
    esac
  done

  tmp="$(mktemp)"
  _litellm_lan_unit >"$tmp"
  if ! $SUDO cmp -s "$tmp" "$unit_path" 2>/dev/null; then
    $SUDO install -m 644 "$tmp" "$unit_path"
    $SUDO systemctl daemon-reload
    changed=1
  fi
  rm -f "$tmp"
  $SUDO systemctl enable litellm-lan.service >/dev/null 2>&1 || true

  if [ "$changed" -eq 1 ] || ! systemctl is-active --quiet litellm-lan.service; then
    log "  (re)starting litellm-lan.service"
    if ! $SUDO systemctl restart litellm-lan.service; then
      log "  WARNING: litellm-lan.service failed — check 'journalctl -u litellm-lan' and"
      log "           'docker compose -f ${LITELLM_LAN_DIR}/compose.yaml logs'."
      return 1
    fi
  fi
  log "  LiteLLM for the LAN: http://${LITELLM_LAN_ADDRESS}:${LITELLM_LAN_PORT}/v1"
}

# This machine's address on the wired lab network, or nothing.
_litellm_lan_address() {
  ip -4 -o addr show scope global 2>/dev/null \
    | awk -v p="$LITELLM_LAN_PREFIX" '{split($4, a, "/"); if (index(a[1], p) == 1) {print a[1]; exit}}'
}

# The site is a bare port, not an address: with an address Caddy would only
# answer requests whose Host header is that address, and a DNS name for the
# gateway would get an empty 200. `bind` is what limits where it listens.
_litellm_lan_caddyfile() {
  cat <<EOF
# Managed by dev-environment/provision/lib/litellm-lan.sh — do not edit by hand.
{
	admin off
	auto_https off
	persist_config off
}

:${LITELLM_LAN_PORT} {
	bind ${LITELLM_LAN_ADDRESS}

	@outside not remote_ip ${LITELLM_LAN_NETWORKS}
	@api path ${LITELLM_LAN_PATHS}

	# route keeps this order; Caddy would otherwise sort the directives.
	route {
		respond @outside 403
		respond /healthz 200
		reverse_proxy @api ${LITELLM_URL#http://}
		respond 404
	}
}
EOF
}

_litellm_lan_compose() {
  cat <<EOF
# Managed by dev-environment/provision/lib/litellm-lan.sh — do not edit by hand.
name: ${LITELLM_LAN_PROJECT}

services:
  caddy:
    image: ${LITELLM_LAN_IMAGE}
    restart: unless-stopped
    # Host networking: LiteLLM is on the host's 127.0.0.1, and Caddy has to see
    # the client's real address to check it.
    network_mode: host
    user: "$(id -u):$(id -g)"
    read_only: true
    # The image's binary carries this file capability and does not start without it.
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]
    environment:
      XDG_CONFIG_HOME: /tmp/config
      XDG_DATA_HOME: /tmp/data
    tmpfs: [/tmp]
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://${LITELLM_LAN_ADDRESS}:${LITELLM_LAN_PORT}/healthz"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
      start_interval: 1s
EOF
}

_litellm_lan_unit() {
  cat <<EOF
# Managed by dev-environment/provision/lib/litellm-lan.sh — do not edit by hand.
[Unit]
Description=LAN door to LiteLLM (Caddy on ${LITELLM_LAN_ADDRESS}:${LITELLM_LAN_PORT})
Requires=docker.service
After=docker.service network-online.target litellm.service
Wants=network-online.target litellm.service

[Service]
Type=oneshot
RemainAfterExit=yes
User=${USER}
WorkingDirectory=${LITELLM_LAN_DIR}
ExecStart=/usr/bin/docker compose up -d --wait --remove-orphans
ExecStop=/usr/bin/docker compose down
TimeoutStartSec=120
# Caddy exits when the LAN address is not there yet, as it can be at boot.
Restart=on-failure
RestartSec=20

[Install]
WantedBy=multi-user.target
EOF
}
