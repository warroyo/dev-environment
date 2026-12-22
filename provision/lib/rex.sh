#!/usr/bin/env bash
# Superlogical Rex helpers for the server bootstrap. Rex runs BESIDE herdr during
# the trial (docs/ARCHITECTURE.md); nothing here touches herdr.
#
#   ensure_rex_server    the pinned apt package, from Superlogical's own repo.
#   install_rex_service  the personal server as a systemd USER service, linger,
#                        the environment drop-in, the boot wake-up, and the
#                        agent skill/hook for Claude Code and Codex.
#   reload_rex_config    every machine: make a running Rex read init.lua again.
#   ensure_rex_host      the Macs: save the server as a host for the CLI.
#
# The first two are Linux server only. The Macs get the app from a Homebrew cask, see
# client-personal-bootstrap.sh and client-work-bootstrap.sh.
#
# Expects the caller to have defined `log` and `$SUDO`, as server-bootstrap.sh
# does, and to have run the chezmoi apply first, so ~/.config/rex/init.lua (the
# resume rule) is in place when the server starts and reads it.

# The version lives HERE and nowhere else, for the same reason as HERDR_VERSION:
# one constant, one place to bump it.
#
# 1.0.1 is the newest build on the `stable` channel (Rex Server 1.0.1, released
# 2026-12-03; confirmed from https://www.superlogical.com/rex/changelog and from
# the channel's own package index at
# https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-amd64/Packages,
# which lists `rex 1.0.1`). 1.0.2-preview.1 exists on the `preview` channel but a
# server we leave running for weeks should not be a preview build. To move to it:
# set REX_CHANNEL=preview and REX_VERSION to the version `apt-cache madison rex`
# shows for that channel.
#
# Package versions are written the way apt writes them, which is why there is no
# "-1" suffix: the index above says `Version: 1.0.1`.
REX_VERSION="${REX_VERSION:-1.0.1}"
REX_CHANNEL="${REX_CHANNEL:-stable}"

# Where the packages live. Every URL below is built from this host. The apt
# preference pin below names the HOST ONLY, because that is what apt calls a
# repository's "origin".
REX_PACKAGE_HOST="pkgs.superlogical.com"
REX_REPO="https://${REX_PACKAGE_HOST}/rex"
REX_APT_KEYRING="/etc/apt/keyrings/rex-archive-keyring.gpg"
REX_APT_KEY_URL="${REX_REPO}/keys/rex-archive-keyring.gpg"

# Fingerprint of the primary key that signs the repository, read from the key
# file at https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg on
# 2026-12-05 ("Superlogical Package Signing <hello@superlogical.com>"). Checking
# it turns "whatever that URL serves today" into "the key we looked at", so a
# changed key stops the bootstrap instead of being trusted silently. If
# Superlogical rotates the key this fails loudly: check the new fingerprint
# against their docs, then update this line.
REX_APT_KEY_FPR="E28636AC71905C6DDE40C1EDFAA6B80F641307A7"

# _rex_install_file <dest> <mode> <content-file> [sudo]
#
# Installs a rendered file only if it differs, and returns 0 if it wrote
# something, 1 if it was already current. The comparison is what makes a re-run
# change nothing, which in turn is what lets the service code below decide
# "did anything change?" honestly.
_rex_install_file() {
  local dest="$1" mode="$2" src="$3" use_sudo="${4:-}"
  local run=""
  [ -n "$use_sudo" ] && run="$SUDO"
  if $run cmp -s "$src" "$dest" 2>/dev/null; then
    return 1
  fi
  $run mkdir -p "$(dirname "$dest")"
  $run install -m "$mode" "$src" "$dest"
  return 0
}

# ensure_rex_server
#
# Adds Superlogical's apt repository, pins its origin above Ubuntu's own package,
# installs rex=$REX_VERSION and holds it. Idempotent. Returns non-zero if the
# package that would be installed is not Superlogical's.
ensure_rex_server() {
  local arch tmp fpr apt_changed=0 installed maintainer candidate

  if ! command -v apt-get >/dev/null 2>&1; then
    echo "  ERROR: rex: this helper only knows apt (the server is Ubuntu)" >&2
    return 1
  fi

  # --- repository signing key ------------------------------------------------
  # The repository's InRelease is PGP-signed (verified: "-----BEGIN PGP SIGNED
  # MESSAGE-----"), and the key is published beside it. Signed-By scopes the key
  # to this one repository; the older apt-key would trust it for every source.
  command -v gpg >/dev/null 2>&1 || $SUDO apt-get install -y gnupg
  tmp="$(mktemp)"
  # No trap: this is sourced into scripts that set their own, and a helper's
  # EXIT trap would silently replace the caller's (same rule as lib/herdr.sh).
  if ! curl -fsSL -o "$tmp" "$REX_APT_KEY_URL"; then
    rm -f "$tmp"
    echo "  ERROR: rex: could not download $REX_APT_KEY_URL" >&2
    return 1
  fi
  # The primary key is the first `fpr` line after `pub`.
  fpr="$(gpg --show-keys --with-colons "$tmp" 2>/dev/null \
    | awk -F: '/^pub:/ {p=1} p && /^fpr:/ {print $10; exit}')"
  if [ "$fpr" != "$REX_APT_KEY_FPR" ]; then
    rm -f "$tmp"
    echo "  ERROR: rex: apt signing key fingerprint is ${fpr:-unreadable}, expected $REX_APT_KEY_FPR" >&2
    echo "         Not trusting it. If Superlogical rotated the key, verify the new one and update REX_APT_KEY_FPR in lib/rex.sh." >&2
    return 1
  fi
  if _rex_install_file "$REX_APT_KEYRING" 0644 "$tmp" sudo; then
    log "Installed the Rex apt signing key (${fpr})"
    apt_changed=1
  fi
  rm -f "$tmp"

  # --- sources + pin ---------------------------------------------------------
  # Same two files install.sh writes (deb822 .sources, and the preferences pin),
  # so a later run of Superlogical's own installer would find nothing to change.
  arch="$(dpkg --print-architecture)"
  tmp="$(mktemp)"
  cat >"$tmp" <<EOF
Types: deb
URIs: ${REX_REPO}/apt
Suites: ${REX_CHANNEL}
Components: main
Architectures: ${arch}
Signed-By: ${REX_APT_KEYRING}
EOF
  if _rex_install_file /etc/apt/sources.list.d/rex.sources 0644 "$tmp" sudo; then
    log "Wrote /etc/apt/sources.list.d/rex.sources (channel ${REX_CHANNEL})"
    apt_changed=1
  fi

  # Debian and Ubuntu ship an UNRELATED package also named rex: (R)?ex, the Perl
  # automation framework, at 1.14/1.16. Those numbers sort above every Rex
  # release until Rex passes them, so without a pin apt installs the Perl tool.
  #
  # Two records, and the order matters (apt uses the first that matches):
  #   1. rex from the Superlogical origin: 1001. Above 1000 so apt will also
  #      DOWNGRADE to it, and above any Default-Release pin (990).
  #   2. every other rex: -1, never install. Without this, unattended-upgrades
  #      (which refuses non-distribution origins while it runs) sees the Perl
  #      rex as the only candidate and "upgrades" Rex to it, turning /usr/bin/rex
  #      into a Perl script and silently removing the service.
  # Taken from install.sh's own comment, which documents exactly that failure.
  cat >"$tmp" <<EOF
Package: rex
Pin: origin ${REX_PACKAGE_HOST}
Pin-Priority: 1001

Package: rex
Pin: release *
Pin-Priority: -1
EOF
  if _rex_install_file /etc/apt/preferences.d/rex 0644 "$tmp" sudo; then
    log "Wrote /etc/apt/preferences.d/rex (pins the Superlogical origin above the Perl rex)"
    apt_changed=1
  fi
  rm -f "$tmp"

  if [ "$apt_changed" -eq 1 ] || ! apt-cache madison rex 2>/dev/null | grep -qF "| ${REX_REPO}/apt "; then
    $SUDO apt-get update
  fi

  # --- prove the candidate is Superlogical's ---------------------------------
  # apt-cache policy names the candidate; madison says which repository it comes
  # from. Both, because the candidate alone cannot tell "pin outranked" from
  # "repository never read": it is the Perl rex in both cases.
  candidate="$(LC_ALL=C apt-cache policy rex 2>/dev/null | awk '/^ *Candidate:/ {print $2}')"
  if ! apt-cache madison rex 2>/dev/null | tr -s ' ' \
       | grep -qF -- "rex | ${candidate} | ${REX_REPO}/apt "; then
    echo "  ERROR: rex: apt's candidate for 'rex' is '${candidate:-none}', which does not come from ${REX_REPO}/apt" >&2
    echo "         That is probably Ubuntu's unrelated Perl package. Another apt preference outranks the pin;" >&2
    echo "         see 'apt-cache policy rex'. Nothing was installed." >&2
    return 1
  fi
  if ! apt-cache madison rex 2>/dev/null | tr -s ' ' \
       | grep -qF -- "rex | ${REX_VERSION} | ${REX_REPO}/apt "; then
    echo "  ERROR: rex: ${REX_VERSION} is not on the ${REX_CHANNEL} channel. 'apt-cache madison rex' says:" >&2
    apt-cache madison rex >&2 || true
    return 1
  fi

  # --- install + hold --------------------------------------------------------
  installed="$(dpkg-query -W -f '${Version}' rex 2>/dev/null || true)"
  maintainer="$(dpkg-query -W -f '${Maintainer}' rex 2>/dev/null || true)"
  case "$maintainer" in
    ''|*[Ss]uperlogical*) ;;
    *) log "Replacing rex ${installed}, an unrelated package of the same name, with Rex ${REX_VERSION}" ;;
  esac

  if [ "$installed" = "$REX_VERSION" ] && [[ "$maintainer" == *[Ss]uperlogical* ]]; then
    log "Rex ${REX_VERSION} already installed"
  else
    log "Installing Rex ${REX_VERSION}"
    # Unhold first so a version CHANGE is possible; re-held below. A package
    # upgrade restarts running Rex services, but the docs say a personal server
    # keeps running (and a shared/login server is not enabled here), so this
    # does not end the live session. Rex only picks up the new binary when the
    # personal server next stops.
    $SUDO apt-mark unhold rex >/dev/null 2>&1 || true
    # --allow-downgrades because the pin legitimately means "go to this version",
    # --force-conf* because a piped/unattended dpkg has no terminal to ask on.
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades \
      -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
      "rex=${REX_VERSION}" || return 1
  fi
  # Hold so an unattended or casual `apt upgrade` cannot move the binary under a
  # running server. Upgrades are a deliberate bump of REX_VERSION above.
  $SUDO apt-mark hold rex >/dev/null

  # `rex version` of the Perl tool prints "(R)?ex"; refuse to carry on with it.
  if rex -v 2>/dev/null | grep -qF '(R)?ex'; then
    echo "  ERROR: rex: /usr/bin/rex is the Perl (R)?ex, not Superlogical Rex" >&2
    return 1
  fi
  echo "  $(rex version 2>/dev/null | head -n1)"
}

# install_rex_service
#
# The personal server as a systemd USER service, owned by `rex server install`.
#
# Why `rex server install` rather than a unit written here: the docs say it
# "enables the rex.socket unit and account lingering ... root isn't required",
# running it again is "safe", and the units it writes track what the binary
# expects. The cost is that the unit text is Superlogical's, not ours, so
# everything we need to change goes in a DROP-IN (see below), which survives
# `rex server install` and package upgrades ("Drop-ins ... are kept").
#
# Idempotent. Honours $CLAUDE_WORKDIR (default ~/workspace).
install_rex_service() {
  local dropin_dir="$HOME/.config/systemd/user/rex.service.d"
  local dropin="$dropin_dir/10-dev-environment.conf"
  local workdir="${CLAUDE_WORKDIR:-$HOME/workspace}"
  local before after changed=0 tmp

  # Every rex command in this function must be unable to START a server. A bare
  # `rex ls` auto-starts a personal server when none is running, and one started
  # from here would inherit THIS shell's environment, which is exactly the
  # CLAUDE_CODE_* leak the drop-in exists to prevent (see lib/herdr.sh), and
  # would then hold the socket systemd needs. `local -x` scopes it to this
  # function and the processes it starts.
  local -x REX_AUTOSTART=0

  command -v rex >/dev/null 2>&1 || {
    log "WARNING: rex is not installed — skipping the Rex service"; return 1; }
  mkdir -p "$workdir"

  # systemctl --user needs the user manager's bus. Over ssh that exists when the
  # user is lingering or logged in; export the path so a non-login shell finds it.
  local -x XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

  # --- linger ----------------------------------------------------------------
  # Without it the user manager, the rex socket and EVERY SESSION die when the
  # last login ends (docs: "your personal server's socket goes away when you log
  # out which will kill all your running sessions"). `rex server install` tries
  # this too ("if possible"); doing it here as well means a failure is visible.
  if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" != "yes" ]; then
    log "Enabling linger for ${USER}"
    loginctl enable-linger "$USER" 2>/dev/null || $SUDO loginctl enable-linger "$USER" || \
      log "WARNING: could not enable linger — Rex sessions will end at logout."
  fi
  for _ in $(seq 1 15); do
    systemctl --user show-environment >/dev/null 2>&1 && break
    sleep 1
  done
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    log "WARNING: no systemd user manager reachable (XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR}) — skipping the Rex service."
    log "         Log in over ssh and re-run, or run: rex server install"
    return 1
  fi

  # Snapshot what systemd would run BEFORE touching anything. `systemctl cat`
  # prints the unit files and drop-ins as they are on disk, so comparing hashes
  # before and after covers vendor units, our drop-in and `rex server install`'s
  # own rewrites with one check, and tells us whether a restart is owed.
  before="$(systemctl --user cat rex.service rex.socket 2>/dev/null | sha256sum)"

  log "Installing the Rex personal server (rex server install)"
  rex server install || {
    log "WARNING: 'rex server install' failed — see its message above."; return 1; }

  # --- environment drop-in ---------------------------------------------------
  # A server hands its environment to every pane. A user manager's environment is
  # not the system manager's clean slate, so be explicit, exactly as
  # herdr-server.service is:
  #   * PATH: the default excludes ~/.local/bin and the npm global bin dir, so
  #     panes could not find claude. (Rex also puts its own bin dir first.)
  #   * UnsetEnvironment: the two CLAUDE_CODE_* markers the herdr comment names
  #     as the damaging ones, in case something ran `systemctl --user
  #     import-environment` from inside a Claude Code session. systemd cannot
  #     unset by glob, so this is the known pair, not a general guarantee.
  tmp="$(mktemp)"
  cat >"$tmp" <<EOF
# Managed by dev-environment/provision/lib/rex.sh — do not edit by hand.
[Service]
Environment=PATH=${HOME}/.local/bin:${HOME}/.krew/bin:${HOME}/.npm-global/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
UnsetEnvironment=CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_MESSAGING_SOCKET
EOF
  if _rex_install_file "$dropin" 0644 "$tmp"; then
    log "Wrote $dropin"
  else
    log "Rex service drop-in already up to date"
  fi
  rm -f "$tmp"

  # --- rex-wake.service ------------------------------------------------------
  # `rex server install` enables rex.socket ONLY. After a reboot the socket
  # listens but rex.service does not run until some client connects, so the
  # saved sessions are not restored and Claude Code conversations (Remote
  # Control ones included) do not resume until a Mac attaches. herdr-server.service
  # starts at boot unconditionally, so without this Rex would not match it. We
  # cannot enable rex.service ourselves without editing Superlogical's units, so
  # this small one-shot of OUR own connects to the socket at boot: socket
  # activation starts rex.service, which restores the sessions and resumes what
  # has a resume rule (init.lua).
  #
  # `rex server status` is the connection. REX_AUTOSTART=0 so that it can only
  # reach the systemd-owned socket and never spawn a server of its own with this
  # unit's environment. The binary path is resolved when the unit is rendered
  # (the .deb installs /usr/bin/rex).
  tmp="$(mktemp)"
  cat >"$tmp" <<EOF
# Managed by dev-environment/provision/lib/rex.sh — do not edit by hand.
[Unit]
Description=Wake the Rex server at boot (connects to rex.socket)
Requires=rex.socket
After=rex.socket

[Service]
Type=oneshot
Environment=REX_AUTOSTART=0
ExecStart=$(command -v rex) server status

[Install]
WantedBy=default.target
EOF
  if _rex_install_file "$HOME/.config/systemd/user/rex-wake.service" 0644 "$tmp"; then
    log "Wrote rex-wake.service"
  else
    log "rex-wake.service already up to date"
  fi
  rm -f "$tmp"

  systemctl --user daemon-reload
  after="$(systemctl --user cat rex.service rex.socket 2>/dev/null | sha256sum)"
  [ "$before" = "$after" ] || changed=1
  systemctl --user reset-failed rex.service 2>/dev/null || true
  # Enabled, not started: starting it would only connect to a socket that the
  # block below is about to bring up anyway. It does not count toward `changed`:
  # nothing about it needs a server restart.
  systemctl --user enable rex-wake.service >/dev/null 2>&1 || \
    log "WARNING: could not enable rex-wake.service — Rex will not start at boot until a client connects."

  # --- start / restart -------------------------------------------------------
  # Restarting ends every program in every session (they are restored, and only
  # programs with a resume rule come back). So: start if down, restart only if
  # the unit changed, and never from inside a Rex pane. Rex sets REX_BLOCK in
  # every terminal it opens (docs, "Command Targets"), which is the test.
  if systemctl --user is-active --quiet rex.service 2>/dev/null; then
    if [ "$changed" -eq 1 ]; then
      if [ -n "${REX_BLOCK:-}" ]; then
        log "NOTE: the Rex unit changed, but this is running inside a Rex pane and a restart"
        log "      would kill this session. Apply it when you are next detached:"
        log "        systemctl --user restart rex.service"
      else
        log "Rex unit changed — restarting rex.service"
        systemctl --user restart rex.service || \
          log "WARNING: rex.service failed to restart — check 'journalctl --user -u rex'."
      fi
    else
      log "rex.service running and unchanged — not restarting"
    fi
  elif rex server status >/dev/null 2>&1; then
    # Something else owns the socket: a server a `rex` command started by hand.
    # Stopping it would end whatever is running in it, and it may be the pane we
    # are in. Leave it, and say how to hand over.
    log "WARNING: a Rex server is running that systemd does not manage (started by hand?)."
    log "         Leaving it alone. To hand over (ends its programs): rex server stop; systemctl --user start rex.service"
  else
    log "Starting rex.service"
    systemctl --user start rex.service || \
      log "WARNING: rex.service failed to start — check 'journalctl --user -u rex'."
  fi

  # --- agent skill and hook --------------------------------------------------
  # Writes ~/.claude/skills/rex and ~/.agents/skills/rex, plus ONE hook each in
  # ~/.claude/settings.json and ~/.codex/hooks.json that tells the agent at
  # session start that it is inside Rex and which session/terminal it is in.
  # Claude Code runs no hooks until the folder is trusted, and Codex skips the
  # hook until it is approved ONCE with /hooks inside Codex: a manual step.
  # Safe to repeat ("unchanged"). chezmoi's modify_settings.json does not remove
  # it; see the report that came with this change.
  log "Setting up the Rex skill for Claude Code and Codex"
  rex skill setup --agent claude --agent codex || \
    log "WARNING: 'rex skill setup' failed — agents will not know they are in Rex."
  log "NOTE: approve the Rex hook once inside Codex with /hooks."
}

# reload_rex_config
#
# Call after apply_dotfiles, on every role. Rex does not watch init.lua, so a
# running server (on a Mac, the app's bundled one) keeps its old actions and
# keys until told to read the file again. Reloads every time, not only when the
# file changed: the file can be current while the running server is not.
# --autostart=false because a server that is not running reads the file when it
# starts, and this must not start one. Never fails the bootstrap.
reload_rex_config() {
  command -v rex >/dev/null 2>&1 || return 0
  if ! rex --autostart=false server status >/dev/null 2>&1; then
    echo "  Rex is not running; it reads init.lua when it starts"
    return 0
  fi
  if rex --autostart=false config reload; then
    echo "  reloaded the Rex config"
  else
    echo "  WARNING: 'rex config reload' failed. Check the file with 'rex config check'."
  fi
}

# ensure_rex_host [label] [endpoint]
#
# Client side (the Macs): saves the server as a Rex host for the `rex` CLI, so
# `rex -S ubuntu-home ls` works from the Mac. Sourced by the client bootstraps;
# nothing above runs on a Mac, this file only defines functions.
#
# It does NOT put the host in Rex for Mac's window. Superlogical's docs: "`rex
# hosts` today is CLI-only. It doesn't sync to your GUI client or across
# machines." Confirmed on the Air on 2026-12-05: `rex hosts list` showed the
# host and `rex hosts check` reached it, and the app listed nothing. So the app
# still needs Add Remote Host once, which this prints. Revisit when Rex syncs
# hosts to the app.
#
# The endpoint is `ssh://claude-server`, not an address, on purpose: ssh
# resolves the name through ~/.ssh/config, which is where the LAN-first Match
# block (personal role) and the work laptop's ~/.ssh/config.local entry already
# decide LAN versus tailnet versus OpenVPN. Safe to repeat: an existing host
# with the same label is left alone.
ensure_rex_host() {
  local label="${1:-ubuntu-home}" endpoint="${2:-ssh://claude-server}"
  if ! command -v rex >/dev/null 2>&1; then
    echo "  NOTE: rex CLI not on PATH yet — add the host by hand: Add Remote Host, ${endpoint}"
    return 0
  fi
  echo "  Rex for Mac does not read CLI hosts: in the app, Add Remote Host… once, ${endpoint}"
  if rex hosts list 2>/dev/null | grep -qiwF -- "$label"; then
    echo "  Rex host ${label} already saved for the CLI"
    return 0
  fi
  if rex hosts add "$label" "$endpoint"; then
    echo "  saved Rex host ${label} (${endpoint}) for the CLI"
  else
    echo "  WARNING: could not save the Rex host — add it by hand: Add Remote Host, ${endpoint}"
  fi
}
