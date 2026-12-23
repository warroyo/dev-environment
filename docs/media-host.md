# Media host: Plex and the *arr stack

The old 2012 Plex PC (AMD FX-4100, 8GB), reinstalled with Ubuntu Server 26.04,
runs Plex, the *arr apps, qBittorrent behind a VPN and Seerr as one
docker compose project. The lab homepage on the Pi
([lab-homepage.md](lab-homepage.md)) links to each app. It replaces the Pop!_OS
install and the old compose stack in `~/torrent-steup`.

Everything is applied by [`ansible/media.yml`](../ansible/media.yml) (role
`media_host`), run from the server:

```sh
ansible/play media --check --diff
ansible/play media
```

## How it fits together

```
media box (Ubuntu, tag:lab + tag:media)       homeNAS
  /opt/media/compose.yaml                       /volume1/media-share
    plex (host network)            ─┐             torrents/
    gluetun (Proton WireGuard)      │             PlexLibrary/
      └─ qbittorrent                ├── /data ──  (one NFS volume)
    prowlarr, flaresolverr, radarr, │
    lidarr                         ─┘
    seerr
  /opt/media/config/<app>   on local disk
```

Why it is laid out this way:

- **Plex runs in the stack, with host networking.** Host networking keeps
  LAN discovery and local-network detection working. There is no hardware
  transcoding: the FX-4100 has no Quick Sync and its Radeon is too old for
  Plex. Viewing is mostly at home, where clients direct-play. Image-based
  subtitles (PGS) force a CPU transcode; pick text (SRT) subtitles in the
  player when there is a choice.
- **No Bazarr, Tautulli, Chaptarr or Audiobookshelf.** Plex searches
  subtitles on demand from the player; with one household watching there is
  no use for Tautulli's history and stats; and books and audiobooks are not
  downloaded. All four were in the first cut and taken out. The books
  already on the NAS stay there, unmanaged.
- **Only qBittorrent is behind the VPN.** It shares Gluetun's network, so if
  the tunnel drops it has no route out. The other apps reach the internet
  directly and keep working when the VPN is down. Prowlarr can send one
  indexer through the tunnel with Gluetun's HTTP proxy, `http://gluetun:8888`.
  The old stack put every app behind Gluetun.
- **One NFS volume, `/data`, for every container.** `torrents/` and
  `PlexLibrary/` are on the same filesystem, so Radarr and Lidarr
  import with hardlinks. The old stack downloaded to a local folder and copied
  every file.
- **Configs stay on local disk.** The apps keep SQLite databases, and SQLite
  corrupts on NFS.
- **Seerr, not Overseerr.** Overseerr was archived on 2026-02-15 and merged
  into Seerr. **Prowlarr, not Jackett**, because it pushes indexers into each app.

## The NAS layout

```
/volume1/media-share            (/data in the containers)
  torrents/{movies,music}       qBittorrent downloads here, by category
  PlexLibrary/Movies            Radarr
  PlexLibrary/music             Lidarr
  PlexLibrary/books, audio-books  old, not managed by the stack
```

The NAS export maps every NFS user to `1024:users`, so everything written
there is owned by that, whatever the container's PUID. `tv/` (from 2021) is
also there, unmanaged: there is no Sonarr in this stack.

## Secrets

Kept on the server, never in this repo:

| File | What |
|---|---|
| `~/.secrets/protonvpn/wireguard-private-key` | Proton WireGuard private key. The config it came from must have NAT-PMP on |

## First run

1. Install Ubuntu Server 26.04: whole disk, no LUKS (it must boot unattended),
   OpenSSH on.
2. Make it a lab target ([lab-access.md](lab-access.md)) with
   `LAB_TAGS=tag:lab,tag:media`, then `lab-ssh-config` and
   `ansible/play lab -K`.
3. `ansible/play media`.
4. Set up the apps in their web UIs, in this order. The lab homepage,
   `http://media-pi:3000`, links to each:
   1. **qBittorrent** (`:8080`, temporary password in `docker logs
      qbittorrent`): set a password, turn on *Bypass authentication for
      clients on localhost* so Gluetun can set the forwarded port, set the
      default save path to `/data/torrents`, and add categories `movies`
      and `music` with save paths under `/data/torrents/`.
   2. **Plex** (`:32400/web`, from a device on the LAN): claim the server,
      add libraries from `/data/PlexLibrary/...`.
   3. **Radarr, Lidarr**: root folders `/data/PlexLibrary/...`,
      download client `gluetun:8080` with the matching category.
   4. **Prowlarr**: add FlareSolverr (`http://flaresolverr:8191`), the
      indexers, then each app under *Apps*, so it pushes the indexers to them.
   5. **Seerr** (`:5055`): sign in with Plex, connect Radarr.
   6. **Quality profiles**: Recyclarr is not in the stack yet. Version 9
      runs as a server that needs its own API key
      (`Server startup failed: Set RECYCLARR_API_KEY`), and it has nothing
      to sync until Radarr is set up. Add it then, with Radarr's API key in
      `~/.secrets/`.

## Checks

```sh
ssh <host> 'docker ps --format "{{.Names}} {{.Status}}"'
ssh <host> 'docker logs gluetun 2>&1 | grep -i "port forward"'
ssh <host> 'docker exec gluetun wget -qO- https://ipinfo.io/ip'   # a Proton IP, not yours
```

`agent` is not in the `docker` group, so these need the admin alias or a
playbook run.

## Not done yet

- The lab homepage shows links and up/down only. Live widgets need each
  app's API key in `~/.secrets/`.
- Recyclarr, for TRaSH quality profiles, waits on Radarr's setup.
- The apps' settings are set by hand in the UIs.
- music-assistant still runs on `ubuntu-home`. It moves to the Raspberry Pi 4
  (Ubuntu Server 26.04, `tag:lab`), not here: it needs host networking and
  mDNS for speaker discovery, and the Pi keeps its memory off this 8GB box.
  It reads `/volume1/media-share/PlexLibrary/music`, Lidarr's root folder.
