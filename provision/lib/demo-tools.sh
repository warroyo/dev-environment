#!/usr/bin/env bash
# Tools for recording CLI demos (docs/cli-demos.md). Server only.
#
#   install_demo_tools   pv, ffmpeg and a font from apt; asciinema, agg and
#                        demo-magic.sh into ~/.local/bin, pinned by sha256.
#
# asciinema and agg are GitHub release binaries because Ubuntu's asciinema is
# the old 2.x, which has no --headless, and agg isn't packaged. demo-magic has
# no releases, so it is pinned to a commit.
#
# To bump one: change its version and its checksum together. GitHub shows a
# release file's sha256 on the release page.
#
# Expects the caller to have defined `log` and `$SUDO`.

ASCIINEMA_VERSION="3.2.1"
ASCIINEMA_SHA256="1b405bbda565b33c3c4718de67fedc3535580603c0694b1ff3fb04f363430a20"
AGG_VERSION="1.9.0"
AGG_SHA256="f111e315cd71056b116302342553dd765b7297579ed511f111d0cedb442aeda6"
DEMO_MAGIC_COMMIT="142f0e70c6242456f166aaa75dd3de829ab7fe73"
DEMO_MAGIC_SHA256="c949dcfa64b491a3e5a80569dd41c901963c06703a94c80a670f151d2fbead05"

# _demo_tool <name> <sha256> <url>: put one pinned file in ~/.local/bin.
_demo_tool() {
  local name=$1 sha=$2 url=$3 dest="$HOME/.local/bin/$1" tmp
  if printf '%s  %s\n' "$sha" "$dest" | sha256sum -c --status - 2>/dev/null; then
    log "$name already at the pinned version"
    return 0
  fi
  tmp="$(mktemp)"
  if curl -fsSL --max-time 120 -o "$tmp" "$url" \
    && printf '%s  %s\n' "$sha" "$tmp" | sha256sum -c --status -; then
    install -D -m 755 "$tmp" "$dest"
    log "$name installed"
  else
    log "WARNING: $name download failed or its checksum did not match, not installed."
  fi
  rm -f "$tmp"
}

install_demo_tools() {
  # pv: demo-magic types with it. ffmpeg and the font: demo-render.
  $SUDO apt-get -o DPkg::Lock::Timeout=600 install -y --no-install-recommends \
    pv ffmpeg fonts-dejavu-core

  if [ "$(uname -m)" = x86_64 ]; then
    _demo_tool asciinema "$ASCIINEMA_SHA256" \
      "https://github.com/asciinema/asciinema/releases/download/v${ASCIINEMA_VERSION}/asciinema-x86_64-unknown-linux-gnu"
    _demo_tool agg "$AGG_SHA256" \
      "https://github.com/asciinema/agg/releases/download/v${AGG_VERSION}/agg-x86_64-unknown-linux-gnu"
  else
    log "WARNING: asciinema and agg are pinned for x86_64 only, skipped."
  fi
  _demo_tool demo-magic.sh "$DEMO_MAGIC_SHA256" \
    "https://raw.githubusercontent.com/paxtonhare/demo-magic/${DEMO_MAGIC_COMMIT}/demo-magic.sh"
}
