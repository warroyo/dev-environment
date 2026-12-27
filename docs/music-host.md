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

## AI features

Music Assistant's *OpenAI Compatible* plugin uses the lab's model for AI Radio,
Music Quiz trivia and answer suggestions, and Smart Playlist descriptions. It
reaches LiteLLM through the LAN door ([ai-on-the-lan.md](ai-on-the-lan.md)).
Set up once, in the web UI; it is kept in `/opt/music/data`.

Settings → Plugins → Add a plugin → **OpenAI Compatible**:

| Field | Value |
|---|---|
| Service | Something else |
| API base URL | `http://10.10.2.116:4001/v1` |
| API key | `~/.secrets/litellm/music-assistant.key` on the server |
| Models | `local-qwen-fast` |
| Image models | empty: the lab serves none |

`local-qwen-fast` has thinking off. The plugin cannot turn it off, and gives up
on an answer after 120 seconds.

## Moving or restoring state

`music_seed` unpacks a tarball of Music Assistant's `/data` into
`/opt/music/data`, only while that folder is empty:

```sh
ansible/play music -e music_seed=/path/on/server/ma-data.tar.gz
```

The move from `ubuntu-home` (2026-12-22) used it with a tarball of
`~/home-server/music-assistant/config`, taken after stopping the old
container.
