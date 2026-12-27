#!/usr/bin/env bash
# Takes herdr off a machine that still has it. Rex replaced it on 2026-12-27.
#
#   remove_herdr   every machine. Does nothing where herdr is already gone.
#
# Expects the caller to have defined `log`, and `$SUDO` on the server.
#
# Delete this file and its three callers once the server and both Macs have run
# their bootstrap.
#
# Left alone on purpose: ~/.config/herdr, which holds saved session layouts. It
# prints a note, and deleting it is up to you.

# remove_herdr
#
# Refuses, without failing the caller, while herdr still has an agent running or
# when this shell is inside a herdr pane: stopping the server ends both.
remove_herdr() {
  local bin="$HOME/.local/bin/herdr" unit=/etc/systemd/system/herdr-server.service
  local agents profile home plugin

  if [ ! -e "$bin" ] && [ ! -e "$unit" ]; then
    return 0
  fi
  if [ "${HERDR_ENV:-}" = 1 ]; then
    log "WARNING: this shell is inside herdr — not removing it. Re-run from Rex or plain ssh."
    return 0
  fi

  if [ -e "$unit" ]; then
    if systemctl is-active --quiet herdr-server.service 2>/dev/null; then
      # Unreadable counts as "in use": better to leave herdr than end a session.
      agents="$("$bin" agent list 2>/dev/null | jq -r '.result.agents | length' 2>/dev/null)" || agents=""
      if [ "$agents" != 0 ]; then
        log "WARNING: herdr has ${agents:-an unknown number of} agent(s) running — not removing it."
        log "         Finish them, then re-run. See them with: herdr agent list"
        return 0
      fi
    fi
    log "Removing herdr-server.service"
    $SUDO systemctl disable --now herdr-server.service >/dev/null 2>&1 || true
    $SUDO rm -f "$unit"
    $SUDO systemctl daemon-reload
    $SUDO systemctl reset-failed herdr-server.service 2>/dev/null || true
  fi

  # The hook in ~/.claude/settings.json and the plugin in Hermes. herdr removes
  # its own, so this has to come before the binary goes.
  if [ -x "$bin" ]; then
    for plugin in claude hermes; do
      "$bin" integration uninstall "$plugin" >/dev/null 2>&1 \
        || log "WARNING: 'herdr integration uninstall ${plugin}' failed"
    done
  fi

  # Our own Hermes plugin, in both profiles, and the pane variables it needed.
  if [ -x "$HOME/.local/bin/hermes" ]; then
    for profile in default restricted; do
      home="$HOME/.hermes"
      [ "$profile" = default ] || home="$HOME/.hermes/profiles/$profile"
      [ -d "$home/plugins/herdr-push-state" ] || continue
      "$HOME/.local/bin/hermes" -p "$profile" plugins disable herdr-push-state >/dev/null 2>&1 || true
      "$HOME/.local/bin/hermes" -p "$profile" config unset terminal.client_env_passthrough >/dev/null 2>&1 || true
      rm -rf "$home/plugins/herdr-push-state"
    done
  fi

  rm -f "$bin"
  log "herdr removed"
  [ ! -d "$HOME/.config/herdr" ] \
    || log "  its saved sessions are still in ~/.config/herdr — delete that folder when you no longer want them"
}
