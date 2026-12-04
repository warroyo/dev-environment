# Second-brain site

The Obsidian vault ([warroyo/second-brain](https://github.com/warroyo/second-brain))
as a read-only website on the tailnet, for reading notes from the phone without
Obsidian or a git client. [Quartz](https://quartz.jzhao.xyz) renders it with
wikilinks, backlinks, the graph and full-text search.

```
 Macs (Obsidian Git)      server (ubuntu-home)                                     iPhone / laptop
 server (dev-log-entry)
        │ push                ┌ sync (alpine/git): fetch every 120 s ┐
        ▼                     │        │ reset to origin              │
 github.com/warroyo/          │        ▼                              │
 second-brain ◀── deploy key ─┤   vault volume /vault/repo            │
   (read-only)                │        │ watched                      │
                              │        ▼                              │
                              └ quartz: build --serve ─ 127.0.0.1:8098 ┘
                                                          │
                              tailscale serve :443 ───────┴──▶ https://ubuntu-home.<tailnet>.ts.net/
```

A note pushed from anywhere is on the site within one fetch interval (120 s) plus
a rebuild of well under a second. The site never reads `~/second-brain`, the
server's working copy, so uncommitted notes stay off it.

## Install

```sh
./provision/second-brain-site-setup.sh
```

`server-bootstrap.sh` runs the same step after the Spanish tutor. It needs:

- Docker.
- `gh auth login` as the user, the first time: the script makes a deploy key
  and registers it on the repo, read-only.
- Tailscale logged in, with HTTPS certificates enabled for the tailnet (already
  true here since the Spanish tutor).

Run it as your own user, not root. It is idempotent: a re-run with nothing
changed rewrites nothing and restarts nothing. Agents never run it; Will does.

## What it installs

| Path or unit | What |
|---|---|
| `second-brain-site.service` | `docker compose up` of the stack, on boot. `restart: unless-stopped` covers crashes. |
| `~/.local/share/second-brain-site/compose.yaml` | generated: the `sync` and `quartz` services and the `vault` volume |
| `~/.local/share/second-brain-site/sync` | generated: the sync container's loop |
| `~/.local/share/second-brain-site/config/quartz.config.yaml` | generated: extends Quartz's defaults |
| `~/.local/share/second-brain-site/site/index.md` | generated: the home page |
| `~/.secrets/second-brain-site/deploy_key{,.pub}` | made once; registered on the repo as `second-brain-site@<host>`, read-only |
| `~/.secrets/second-brain-site/known_hosts` | GitHub's SSH host keys, from its meta API |
| `tailscale serve` on `:443` | `http://127.0.0.1:8098` at `https://ubuntu-home.<tailnet>.ts.net/` |

The settings are variables at the top of `lib/second-brain-site.sh`. Each can be
overridden for one run in the environment, for example
`SECOND_BRAIN_SITE_PULL_EVERY=60 ./provision/second-brain-site-setup.sh`.

## How it works

**Both images are public and pinned:** `ghcr.io/jackyzha0/quartz:5.4.2` (built
by the Quartz repo's own workflow) and `alpine/git:v2.54.1`. Nothing is built
on the host. The vault and the deploy key are the only private inputs.

**The pull is inside the stack**, not a host timer, so the stack needs only
Docker, the key and a port, and moves to another machine as it is. The `sync`
container fetches and, when `origin` moved, runs `git reset --hard origin/HEAD`.
The clone is a mirror that nothing writes to, so a reset loses nothing and a
force-push upstream is followed instead of stopping a `pull --ff-only`.

**Quartz runs `build --serve`**, which watches the content folder and rebuilds
only what changed. Its server listens on every interface, so the stack uses a
bridge network and publishes only `127.0.0.1:8098`. The hot-reload WebSocket
is not published, so an open page does not refresh itself; reload it.

**The home page** is generated, because the vault has no `index.md` and Quartz
makes no page for the content root. The sync loop copies it into the clone,
untracked and excluded. If the vault gets its own `index.md`, that one wins.

**Hidden from the site:** `.git`, `.obsidian`, `.tools`, `.claude` and
`CLAUDE.md`. Everything else in the vault is published to the tailnet.

**Dates:** the Quartz image has no git, so notes get no git dates. "Created"
comes from frontmatter; "modified" is the file's mtime in the clone, which is
when the sync last changed it.

**Turned off:** analytics, the per-page preview images (`og-image`, costly on
this CPU), `cname` and Quartz's footer links.

## Tailnet only

There is no login on the site, and the vault holds client-lab notes, so the
tailnet is the only access control. The lib never calls `tailscale funnel`, and
both it and `verify-server.sh` fail if a Funnel is open. Never publish the
vault to GitHub Pages, Obsidian Publish or any other public host.

## Update

Put the new tag in `SECOND_BRAIN_SITE_QUARTZ_IMAGE` in `lib/second-brain-site.sh`
and re-run `./provision/second-brain-site-setup.sh`. Read the Quartz release
notes first: a release can change the defaults the config extends.

## Troubleshooting

```sh
systemctl status second-brain-site --no-pager
docker compose -p second-brain-site logs --tail 20 sync     # "now at <sha>" after each change
docker compose -p second-brain-site logs --tail 20 quartz   # build and rebuild output
curl -sI http://127.0.0.1:8098/
```

- **New notes do not appear.** Check the sync log. `Permission denied (publickey)`
  means the deploy key was removed from the repo: re-run the setup script.
- **The site is stuck on old content after a vault restructure.** Drop the
  clone and let it re-clone: `docker compose -p second-brain-site down -v`,
  then `sudo systemctl restart second-brain-site`.
- **Remove it.** `sudo systemctl disable --now second-brain-site`,
  `sudo tailscale serve --https=443 off`, and delete the deploy key on GitHub
  (`gh repo deploy-key list -R warroyo/second-brain`).
