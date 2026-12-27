# Music host: Music Assistant on the Raspberry Pi

`media-pi`, a Raspberry Pi 4 (4GB) on Ubuntu Server 26.04 arm64, runs Music
Assistant. It replaces the container started by hand on `ubuntu-home`.

Applied by [`ansible/music.yml`](../ansible/music.yml) (roles `docker_host`
and `music_host`), run from the server:

```sh
ansible/play music --check --diff
ansible/play music
ansible/play music --tags status
```

## Layout

- One compose project in `/opt/music`, with Music Assistant's state in
  `/opt/music/data`.
- **Host networking.** Music Assistant finds speakers (AirPlay, Chromecast,
  Sonos and others) with mDNS and streams to them, which needs the host's
  network. Web UI on `:8095`.
- **The library is `/volume1/media-share/PlexLibrary/music` on the NAS**,
  mounted read-only as a docker NFS volume at `/media/music`. Lidarr, on the
  media box, writes there. In Music Assistant, add it as a *Filesystem (local
  disk)* provider at `/media/music`.

## Why a Pi and not the media box

It needs host networking, which Plex already uses on the media box, and the
Pi keeps its memory off that 8GB machine.

## Setup

1. Flash Ubuntu Server 26.04 (64-bit) with Raspberry Pi Imager.
2. Make it a lab target ([lab-access.md](lab-access.md)) with
   `LAB_TAGS=tag:lab,tag:music`, then `lab-ssh-config` and
   `ansible/play lab -K`.
3. `ansible/play music`.

## Asking for music: MCP

Music Assistant's own AI plugins (*OpenAI Compatible* and the features on top of
it) only write text such as playlist descriptions and trivia; they do not choose
songs, so they are not set up. For recommendations an agent uses the built-in
MCP server (Settings → AI → *Enable the built-in MCP server*) through LiteLLM's
MCP gateway ([mcp-gateway.md](mcp-gateway.md)). Hermes `lab` and Claude Code have access.

It can search the library and the connected streaming services, read recently
played tracks, favorites and playlists, play and control players, and add tracks to an existing playlist.
It cannot create a playlist.

1. In Music Assistant, Settings → Profile → Security → Long-lived access
   tokens: create one named `litellm`.
2. On the server, paste it when asked:

   ```sh
   install -d -m 700 ~/.secrets/music-assistant
   (umask 077; read -rs t; printf '%s\n' "$t" > ~/.secrets/music-assistant/mcp-token)
   ```

3. Run `./provision/local-ai-setup.sh`, then restart Hermes:
   `hermes gateway stop --all && hermes gateway start`.

The token acts as the user who made it, and only LiteLLM holds it.

## Moving or restoring state

`music_seed` unpacks a tarball of Music Assistant's `/data` into
`/opt/music/data`, only while that folder is empty:

```sh
ansible/play music -e music_seed=/path/on/server/ma-data.tar.gz
```

The move from `ubuntu-home` (2026-12-22) used it with a tarball of
`~/home-server/music-assistant/config`, taken after stopping the old
container.
