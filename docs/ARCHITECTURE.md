# Architecture

This repo has two independent layers:

1. **General terminal and editor defaults** — shell config, Ghostty, herdr, tmux,
   general VS Code settings, common CLI tools (`ripgrep`/`fd`/`bat`/`eza`/`fzf`,
   plus `kubectl`/krew/`kubectx`), and everyday aliases/scripts. Applies to
   **every** machine, including the restricted work laptop.
2. **The remote Claude Code layer** — the persistent, always-on Claude Code
   host, and the clients that reach it. The *host* half is the server alone.
   The *client* half — `claude-attach`, `claude-env`, `claude-vscode`, their
   aliases — applies everywhere, including the work laptop: those are SSH
   clients that execute nothing Claude-related locally, and reaching the
   server is what a client machine is for.

A single chezmoi source directory ([`dotfiles/`](../dotfiles)) manages both at
once: layer 1 is unconditional, layer 2 is excluded by
[`.chezmoiignore.tmpl`](../dotfiles/.chezmoiignore.tmpl) based on the machine's
declared **role**.

## Roles

Machines are described by role, not by name. Each bootstrap script writes its
role to `~/.config/chezmoi/chezmoi.toml`, outside the repo.

| Role | Purpose | Reaches the server via |
|---|---|---|
| `server` | Sole Claude Code host, always on | — |
| `personal` | Full client | Mesh VPN |
| `work` | Restricted client — never *installs or runs* Claude Code locally; attaches to the server's session over SSH like any client | Split-tunnel VPN to the LAN |
| `restricted` | Default for any undeclared machine; same as `work` | — |

**What "restricted" restricts.** The line is local execution, not the name of a
file. A restricted machine never has the CLI or the IDE extension installed and
gets no file that runs `claude` in its own shell (`claude-session` is server
only). It does get the SSH clients that attach to the session on the server.
Enforcement lives where an install would actually happen: no install step in
`client-work-bootstrap.sh` (which verifies the absence at the end),
`claude-code.autoInstallIdeExtension: false` in the managed VS Code settings,
and `CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1` from `70_work_guard.sh`.

Two further pieces sit outside the role system:

- An **out-of-band KVM** attached to the server's hardware, on its own
  independent mesh-VPN node. It's the recovery path when the server is
  unreachable over SSH.
- A **second, unrelated VPN environment** — a separate third-party network
  reached only through its own OpenVPN client, used for Claude Code work in
  that environment. It is *not* the same tunnel the work laptop uses to reach
  the LAN (see [the second VPN environment](#the-second-vpn-environment)).

## Why one always-on host

Session state — the running `claude` process, its context, any long-lived
background work — lives entirely on the server, in a [herdr](https://herdr.dev)
session kept alive by systemd (`herdr-server.service`). No client holds any of
it. Closing a laptop never matters, because nothing Claude-related runs on a
laptop.

herdr replaced tmux here on 2026-08-19. The reason was not multiplexing, which
tmux did fine, but that herdr tracks each pane's agent as an agent: it knows
whether claude is idle, working, blocked on a prompt, or done, and exposes that
over a socket API. That turns three things from guesswork into queries — the
sidebar showing every session's state at once, `verify-server.sh` asking
directly whether claude is running rather than walking a pane's process tree,
and anything that lists sessions reporting state instead of a bare "running". tmux is still
installed for ad-hoc use, and `claude-tmux.service` is still on disk but
disabled, so handing the session back is two `systemctl` commands rather than a
re-provision.

### Rex beside herdr (the trial)

[Superlogical Rex](https://www.superlogical.com/rex/docs) runs beside herdr during
a trial, not instead of it. The server is a systemd **user** unit (`rex.service`,
socket-activated, kept up by lingering, started at boot by `rex-wake.service`)
installed by `provision/lib/rex.sh`. There is no Rex `claude-main`: you pick or
create one session per project in the app, or run `claude-open --rex <dir>`.
herdr's unit, socket and state are untouched. The Macs attach with Rex for Mac over `ssh://claude-server`. herdr
stays for the iPhone, the EliteBook, Hermes and as the plain-terminal way in,
because Rex has no Linux or terminal client. Agent-to-agent waiting and prompting
through Rex comes later, when Hermes moves. See
[`rex-cheatsheet.md`](rex-cheatsheet.md).

## Access paths

- **`personal` → server**: mesh VPN, direct. `claude-attach` runs a herdr
  client locally and bridges it to the server's herdr session over ssh, so the
  TUI renders on the laptop and a clipboard image paste reaches the remote
  pane. `claude-attach --mosh` runs the client on the server instead, which is
  the shape that survives a roaming link; `claude-attach --tmux` is the escape
  hatch for when the herdr server itself is what's broken.
- **`work` → server**: split-tunnel VPN routed to the LAN only — no
  `redirect-gateway`, so it never fights a corporate VPN's routing. Same
  `claude-attach` workflow as `personal`, but `claude-server` has to be defined
  in `~/.ssh/config.local` because the managed tailnet Host block is skipped for
  this role. Claude Code itself is never installed on it; see
  [`docs/client-work-setup.md`](client-work-setup.md).
- **Out-of-band KVM**: keyboard/video access to the server's hardware when SSH
  is unavailable — a bad kernel update, a network misconfiguration — without
  needing physical presence.
- **Second VPN environment**: an on-demand OpenVPN client on the server,
  reached via `claude-env`, a separate *named* herdr session. Named rather than
  a workspace inside `claude-main`: a named session gets its own server and
  socket, so nothing from that environment appears in the main session's
  sidebar.
- **Phone → server**: Rex for iOS, host `ssh://<user>@ubuntu-home`, with the
  Tailscale app on the phone. Tailscale SSH shows its browser check in the
  app (the same 12-hour check as the Macs, which is why the phone needs no
  key) and then connects. The app's pairing option needs Rex's built-in
  Tailscale (`rex server tailscale pair`), which is deliberately off. The
  fallback is Termius + Mosh into herdr (`tput reset; herdr`, see
  [`docs/herdr-cheatsheet.md`](herdr-cheatsheet.md)). A Telegram bot used to
  do this job and was retired 2026-12-05: it was the one access path that
  wasn't SSH, so it was the one with a bearer token that could leak.
- **Phone → Hermes**: Hermes' own Telegram gateway, a bot that chats
  with the `lab` profile directly, always on. It relays messages, so the session it gives the phone has the lab
  profile's reach. Allow-listed to Will, silent to everyone else. See
  [`docs/local-ai.md`](local-ai.md#on-telegram).
- **Phone → server, Codex**: the ChatGPT app, but the remote-control
  shape is not the same as Claude Code's. Claude Code enables Remote Control
  per session; Codex has one app-server daemon per machine (`codex-app-server.service`), paired
  once with the ChatGPT app, that every session joins with
  `codex --remote unix://`. So the unit of trust is this host, not a
  conversation, and a session started without that flag is invisible to the app
  while looking perfectly healthy on the server. See
  [`docs/server-setup.md`](server-setup.md#10-manual-codex-from-the-chatgpt-app-pair-this-machine-once).

## sshd binding

Over the tailnet, sshd is not what answers. The server runs **Tailscale SSH**
(`tailscale set --ssh`), which takes port 22 on the tailnet address and
authorizes by the tailnet policy, the same model as the lab targets in
[`docs/lab-access.md`](lab-access.md). The server stays untagged, so the
policy's `autogroup:self` rule applies: a browser check per connecting device,
held for 12 hours, and no `authorized_keys` for tailnet clients. A new device,
such as the phone, needs only the Tailscale app. The sshd bindings below are the
LAN path and the fallback when Tailscale is down; LAN logins use keys only.
`server-bootstrap.sh` writes `/etc/ssh/sshd_config.d/10-key-only.conf`
(`PasswordAuthentication no`, no root), and `client-personal-bootstrap.sh`
installs the Air's key, so run that on the Air first.

sshd binds only to the server's mesh-VPN address and its LAN addresses, set by
[`provision/server-bootstrap.sh`](../provision/server-bootstrap.sh) — never a
WAN address. Both remote paths therefore work while the server has no SSH
surface on the public internet: even with the WAN address, nothing is listening.

"LAN addresses" is plural on purpose. The server has more than one LAN
interface on different VLANs, and every RFC1918 address on a physical interface
gets bound, so the VPN-to-LAN path works regardless of which VLAN the gateway
routes it into. **The RFC1918 filter is what enforces the never-WAN rule** — a
public address wouldn't match the filter, so it can never be bound.

Two implementation notes that are easy to get wrong:

- On Ubuntu 22.10+ ssh is **socket-activated**, and `sshd_config`'s
  `ListenAddress` is ignored entirely — binding comes from `ListenStream=` in
  `ssh.socket`. Writing only an `sshd_config` drop-in on such a system silently
  leaves ssh listening everywhere. The script detects which mechanism is live
  and configures that one.
- Binding a mesh-VPN address that isn't assigned yet at boot would make ssh
  fail to start and take out the LAN path too, so the config permits non-local
  binds.

This all assumes **the gateway forwards no ports to the server on WAN**. That's
a manual check in the gateway's UI — it can't be verified from the server.

## The second VPN environment

That environment's OpenVPN client runs **directly on the server** under
systemd (`openvpn-client@client-env`), with its own named herdr session
(`claude-env`, distinct from `claude-main`).

It was originally isolated inside a `gluetun` container in its own network
namespace, on the stated constraint that this client and the mesh VPN must
never share a routing table. That constraint was written for a full-tunnel
config and does not describe the actual `client-env.ovpn`:

- The file sets no `redirect-gateway`, so it never touches the default route.
- The mesh VPN is a `/32` resolved through its own routing table (`ip rule`
  5270 → table 52), and `100.64/10` overlaps none of the pushed subnets.
- The LAN's `10.10.2.0/24` is more specific than the pushed `10.0.0.0/10`, so
  the LAN and the default gateway keep winning.

The one genuine collision was the pushed `172.17.0.0/24` against Docker's
default bridge `172.17.0.0/16`: `/24` beats `/16`, so the tunnel would have
captured exactly the range `docker0` hands out. `server-bootstrap.sh` moves
`docker0` via `/etc/docker/daemon.json` instead.

Running on the host also means Claude Code in this session gets the real home
directory, ssh keys, gitconfig and editor — none of which existed in the
container.

### Connecting is always explicit

The tunnel is **not enabled at boot**. That environment's identity is a
certificate shared with other machines, and the server accepts only one live
connection per identity, so auto-connecting would silently take the session
from whoever else is on it:

```sh
client-vpn up      # connect
client-vpn status  # unit state + tun0 + route count
client-vpn down    # disconnect, freeing the shared identity
```

`claude-env` warns when the tunnel is down but never brings it up, for the same
reason.

### The server routes that environment for other machines

Because only one connection to it may exist, the server holds it and forwards
for everyone else: `10.20.0.0/16` and the lab resolver `172.30.0.53` are routed
out `tun0`, masqueraded so the lab — which has no route back to this LAN, let
alone to the gateway's Teleport pool — can answer. The forward rules are scoped
by destination rather than by inbound interface on purpose: this box has LAN
legs on two VLANs, and pinning them to one silently broke clients on the other
(requests forwarded, every reply dropped). That same property is what later
made the tailnet path free: a packet arriving on `tailscale0` matches the rules
a LAN packet does, so adding it needed no new rule.
`lab-routing.service` owns the `FORWARD` and NAT rules and reinstalls them on
boot; `verify-server.sh` checks them against the kernel.

Clients reach those rules two different ways, because the two laptops are on
different networks:

- **`work`** — over the gateway, which needs a static route for
  `10.20.0.0/16` pointing at this box, and whatever carries the laptop home
  (the split-tunnel OpenVPN profile, or Teleport on a travel router) has to
  pass that route on.
- **`personal`** — the server advertises `10.20.0.0/16` as a Tailscale subnet
  route (`tailscale set --advertise-routes`, not `tailscale up`, which resets
  every preference it isn't given). The route then follows the laptop onto any
  network, with no gateway configuration anywhere and no travel router.
  Advertising alone is not enough: an unapproved route is silently absent on
  every client, which is why `verify-server.sh` checks advertised and approved
  as separate things.

Names are a separate mechanism, because routing alone was not enough. dnsmasq
runs here on **port 5300** forwarding `corp.example` into the tunnel, and clients
point `/etc/resolver/corp.example` at this box rather than at the lab resolver — the
work laptop at its LAN address, the personal laptop at its tailnet address,
which `client-personal-bootstrap.sh` resolves with `tailscale ip -4` at
provision time rather than hardcoding. Port 5300 is kept for both even though
the tailnet needs no defence against port-53 interception (those queries ride
inside WireGuard): one dnsmasq holds one port, and a second instance on 53
would buy nothing.

Names the lab resolver does not have go in `~/.config/client-lab.hosts`, in
`/etc/hosts` layout (see
[`provision/client-lab.hosts.example`](../provision/client-lab.hosts.example)).

The client lab's real zone, subnet, resolver and names are not in this repo.
They live in two local files on the server, `~/.config/client-lab.env` and
`~/.config/client-lab.hosts`, loaded by `provision/lib/client-lab.sh`; the
`.example` files beside them show the shape. Every name and address for the
client lab in these docs (`corp.example`, `10.20.0.0/16`, `172.30.0.53`) is a
stand-in. Without the files, the routing and split-DNS steps are skipped.
`server-bootstrap.sh` renders each line as a dnsmasq `host-record`, so every
client gets the name with no change on the client side. This box's own
`/etc/hosts` stays out of it (`no-hosts`): an entry there resolves only here.

Pointing at `172.30.0.53:53` directly is what it did first, and it failed the
moment the laptop sat behind a gateway that DNAT's all port-53 traffic to
itself — the route was intact and traceroute proved it, but traceroute never
sends anything on 53. See [`docs/client-work-setup.md`](client-work-setup.md)
§6 for the full diagnosis; the reusable part is that the interceptor answers
*faster* than the real resolver can, so latency is the tell.

The rules are installed directly rather than through `ufw`, which is present
but disabled here — see [`docs/server-setup.md`](server-setup.md) §6 for why
that is not as obvious as `systemctl is-active ufw` makes it look.

Only those two prefixes, deliberately: the pushed `10.0.0.0/10` and
`172.17.0.0/24` are exactly the collisions described above, and handing them to
a laptop that has to keep working on other people's networks would move the
problem rather than solve it.

This replaced an `ssh -D` SOCKS proxy (`browser-vpn`), which was SOCKS over SSH
over the gateway's WireGuard tunnel — TCP inside TCP, one full round trip per
handshake and per name lookup. It was kept for a while as a fallback and has
since been deleted: the routed path plus split DNS covers every network the
laptop actually works from, and a second, slower way to reach the same hosts
was one more thing to keep true.

## Apps on the server

Small services that run on `ubuntu-home` as Docker compose stacks, each
installed by its own `provision/*-setup.sh` (also run from
`server-bootstrap.sh`) and owned by a systemd unit. Apps are code in this
repo; agents query and troubleshoot them but never install or change them by
hand.

| App | Port | Reached by | Doc |
|---|---|---|---|
| Content curator | `127.0.0.1:8090` | loopback; agents through the LiteLLM MCP gateway | [content-curator.md](content-curator.md) |
| Spanish tutor | `127.0.0.1:8096` | loopback, and `https://ubuntu-home.<tailnet>.ts.net:8443/` from the phone | [spanish-tutor.md](spanish-tutor.md) |
| Outfit picker | `8097` on `127.0.0.1` and the LAN address | home Wi-Fi and the wired lab network over HTTP, and `https://ubuntu-home.<tailnet>.ts.net:8444/` | [outfit-picker.md](outfit-picker.md) |
| LiteLLM, LAN door | `4001` on the LAN address | apps on the wired lab network, API paths only, a key each | [ai-on-the-lan.md](ai-on-the-lan.md) |
| Second-brain site | `127.0.0.1:8098` | loopback, and `https://ubuntu-home.<tailnet>.ts.net/` from the phone | [second-brain-site.md](second-brain-site.md) |

The Spanish tutor is the lab's first `tailscale serve`: it publishes a loopback
port to tailnet members only. There is no Funnel anywhere, and
`verify-server.sh` fails if one appears. The tutor's image is built on the host
from a pinned commit of its private repo rather than pulled from a registry.

## Definition of Done

- [ ] Closing a laptop never interrupts a Claude Code session — session state
      lives only on the server.
- [ ] The work laptop never has Claude Code installed (CLI or IDE extension)
      and never runs it locally, but has the same terminal/editor defaults as
      every other machine and can attach to the server's session over SSH.
- [ ] The two VPN paths never contend for the server's default route.
- [ ] A server reboot restores everything — mesh VPN, ssh bindings,
      and the `claude-main` herdr workspace with `claude` already running — with
      no manual steps (verify per [`docs/server-setup.md`](server-setup.md)).
- [ ] The role scheme fails closed: a machine that never declared a role gets
      the general layer only.
