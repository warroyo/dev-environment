# Lab homepage

One page with every app on every lab machine, grouped by machine, and a
green or red dot for each one the page can check. It is
[Homepage](https://gethomepage.dev) on the Raspberry Pi (`media-pi`), at
`http://media-pi`.

Applied by [`ansible/music.yml`](../ansible/music.yml) (role `lab_homepage`),
which runs everything on the Pi:

```sh
ansible/play music --tags status   # read-only
ansible/play music
```

## What it shows

| Group | Apps |
|---|---|
| Watch · media-home | Plex, Seerr |
| Manage · media-home | Radarr, Lidarr, Prowlarr, qBittorrent |
| Music · media-pi | Music Assistant |
| Agents · ubuntu-home | Second-brain site, Spanish tutor, Wardrobe |
| Infrastructure | homeNAS (DSM), UniFi, glkvm, Grafana Cloud |

To add an app, add it to `lab_homepage_groups` in
[`roles/lab_homepage/defaults/main.yml`](../ansible/roles/lab_homepage/defaults/main.yml)
and run the play.

## How it works

- **Links use bare host names** (`media-home`, `homeNAS`, `glkvm`), so they
  work at home with or without Tailscale: MagicDNS answers for tailnet
  machines, and the UniFi gateway answers from DHCP host names. Away from
  home, the tailnet machines work over Tailscale; the NAS, UniFi and glkvm
  need UniFi Teleport. The second-brain site and the Spanish tutor
  (`ubuntu-home.<tailnet>.ts.net`) are on the tailnet only, by design. The
  wardrobe has two links: "Wardrobe" uses the LAN address and works at home
  without Tailscale, and "Wardrobe (away)" uses the tailnet.
- **Checks go over the LAN.** The Pi is a tagged tailnet node, and tagged
  nodes cannot open connections into the tailnet (see
  [lab-access.md](lab-access.md)), so `siteMonitor` probes the LAN
  addresses in `lab_lan`. Keep those fixed with DHCP reservations in UniFi.
  The second-brain site and the Spanish tutor are published only on the
  tailnet with `tailscale serve`, so they show links without a dot.
- **Nothing private in the repo.** The tailnet's DNS suffix and the Grafana
  Cloud URL are read on the server when the play runs, from `tailscale
  status` and `~/.secrets/grafana/dashboards.env`.

## Why the Pi

It is always on and draws a few watts, and it stays up while the media box or
`ubuntu-home` restarts, which is when the page is most useful.

## Not done yet

- Container status per host (Homepage's docker integration) needs a
  read-only docker socket proxy on each docker host.
- Live widgets (queues, download speed, the VPN's IP) need each app's API
  key.
- Health over time stays in Grafana Cloud. Alloy scrapes only the EVO-X2's
  node_exporter so far (`ALLOY_NODE_TARGETS` in `provision/lib/alloy.sh`);
  `media-home` and `media-pi` are not scraped yet.
