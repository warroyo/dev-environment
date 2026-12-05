# Server setup (role: `server`)

The sole, always-on Claude Code host. See
[`docs/ARCHITECTURE.md`](ARCHITECTURE.md) for why session state lives here
and nowhere else.

## 1. Run the bootstrap script (first pass)

```sh
git clone <this-repo-url> ~/dev-environment
cd ~/dev-environment
./provision/server-bootstrap.sh
```

Installs zsh (and sets it as your login shell), herdr, tmux + tpm, mosh,
`ripgrep`/`fd`/`bat`/`eza`/`fzf`, Tailscale, Docker, kubectl + krew +
`kubectx`/`kubens`, Node.js, Terraform, and chezmoi, writes the
`herdr-server.service` systemd unit that holds the persistent session and the
OpenVPN client config, and leaves a disabled `claude-tmux.service` on disk as
the way back to tmux.

Two warnings are expected on this first run and are not errors:

- **sshd lockdown skipped** — Tailscale has no IP yet. Fixed by step 4.
- **`claude` not on PATH** — the CLI isn't installed yet. Fixed by step 2.

The script is idempotent; you'll run it again in step 4. Note that Docker
group membership doesn't apply to your current shell session until you log
out and back in — the script uses `sudo docker` internally to work around
that, but your own `docker` commands will need a fresh login.

The script now also installs the Claude Code CLI and the Codex CLI, installs
OpenAI's Codex plugin for Claude Code (`codex@openai-codex`, which gives
`/codex:review`, `/codex:rescue` and friends), applies the dotfiles via chezmoi, installs the tmux plugins, and sets up the
persistent herdr session — those are no longer separate manual steps.

## 2. Authenticate the Claude Code and Codex CLIs

Installation is handled by the script. The **first-run login is an
interactive browser/OAuth flow** and stays manual — run `claude` once and
follow the prompts, then the same for `codex login`.

Because the server is headless, the shell config aliases `$BROWSER` to print
URLs rather than launch a browser; Ghostty renders them as clickable links,
so clicking opens the browser on your Mac. See
[`docs/ARCHITECTURE.md`](ARCHITECTURE.md). Same mechanism, same fix, for
either CLI's OAuth flow.

**Codex needs MFA on the account** if you want to drive it from the ChatGPT
app. Enrolling this machine for remote control is refused otherwise, and the
error says so only if you go looking:

```
remote control server enrollment failed ... HTTP 403 Forbidden
{"detail":"Multi-factor authentication required"}
```

Enable 2FA on the ChatGPT account first, then `codex login`. Everything local
(sessions on the server, `claude-attach`, the CLI itself) works without it —
only the phone half is gated. See section 10.

## 3. `tailscale up`

Either supply an auth key and let the script do it:

```sh
TAILSCALE_AUTHKEY=tskey-auth-... ./provision/server-bootstrap.sh
```

(generate the key at
<https://login.tailscale.com/admin/settings/keys> — the key itself has to
come from the web UI), or do it interactively:

```sh
sudo tailscale up
```

Confirm the machine shows up in your tailnet and note its Tailscale hostname
(should be `ubuntu-home`; used throughout `dotfiles/.chezmoidata.yaml` and
the SSH config template).

## 4. Run the bootstrap script again

```sh
./provision/server-bootstrap.sh
```

Now that Tailscale has an IP, this run locks ssh down to the Tailscale IP
and the LAN IP only, never WAN.

**Ubuntu 24.04 uses socket activation** (`ssh.socket`), where
`sshd_config`'s `ListenAddress` is ignored entirely — binding is controlled
by `ListenStream=` in the socket unit. The script detects which mechanism is
live and configures the right one, so the authoritative check is what's
actually listening, not what's in `sshd_config`:

```sh
sudo ss -tlnp | grep :22
```

You should see one entry per LAN address plus the Tailscale address, and
**no** `0.0.0.0:22` or `*:22`. A wildcard bind means ssh is still listening
on every interface.

The script binds **every** RFC1918 address on a physical interface, not just
the one on the default route — this server has more than one LAN interface
(ethernet and wifi, on different VLANs), and the work laptop's
OpenVPN-to-LAN traffic can arrive on either depending on how the UDM SE
routes between the VPN pool and each VLAN. Binding all of them means the
listener is never the reason a path fails. `docker0`, loopback and
`tailscale0` are excluded (Tailscale is added explicitly).

**These addresses must be DHCP reservations or static.** The bind is written
as a literal address, and `FreeBind` means ssh still *starts* successfully
if an address is gone — it just silently stops accepting on it. If you
change a reservation on the UDM SE, re-run this script.

### If the work laptop can reach the server but SSH hangs

That's a routing symptom, not a binding one. The server's default route
exits via one VLAN's gateway, so a request arriving on the *other* LAN
interface gets its reply sent back out the default route — an asymmetric
flow that a stateful firewall may drop. Check that the UDM SE permits the
VPN pool to reach whichever VLAN you're targeting, and prefer connecting to
the address on the same VLAN the OpenVPN pool routes into.

## 5. Dotfiles, herdr and tmux plugins — automated

All done by the bootstrap script; nothing to run by hand.

It applies both layers (general + Claude-specific) on the server, including
the `CLAUDE_CODE_TMUX_TRUECOLOR=1` export specific to this machine, then
installs `tmux-resurrect` and `tmux-continuum` via tpm's `install_plugins`
(the scripted equivalent of pressing `prefix + I`).

One ordering detail the script handles: if a tmux server was started at boot
*before* `~/.tmux.conf` existed, that server never sourced the config and tpm
aborts with "Tmux Plugin Manager not configured in tmux.conf". The script runs
`tmux source-file ~/.tmux.conf` against the live server first.

It then calls `install_herdr_service` from
[`provision/lib/herdr.sh`](../provision/lib/herdr.sh), which installs the pinned
herdr binary (checksum-verified against `herdr.dev/latest.json`), writes and
enables `herdr-server.service`, installs herdr's Claude Code integration,
disables `claude-tmux.service` if an earlier run had enabled it, and creates the
`claude-main` workspace with claude running in it.

That lives in `lib/` rather than in a script of its own because it is one step
of provisioning this machine, not a thing you run separately — the same reason
`lib/chezmoi-apply.sh` and `lib/lab-dns.sh` are there. `ensure_herdr`, in the
same file, is what the two macOS bootstraps call to install the client.

### Upgrading herdr

Change `HERDR_VERSION` in `provision/lib/herdr.sh` and re-run the bootstrap on
the server first, then on each Mac. Installing the new binary does not change
the server that is already running, so `install_herdr_service` compares
`herdr status server` with the binary on disk and restarts
`herdr-server.service` when they differ.

That restart kills every pane in the session. Run from inside herdr, the script
skips it and prints the command instead, so run it from a plain SSH shell
(`ssh claude-server`, not `claude-attach`), or run this once you are detached:

```sh
sudo systemctl restart herdr-server.service
```

Claude Code conversations come back through the Claude Code integration.
Hermes workers do not, so finish delegated jobs first. Afterwards, re-run
`./provision/local-ai-setup.sh` so `herdr integration install hermes` and the
`herdr-push-state` plugin are put back for the new version, and check with
`herdr status server` that the server and client agree.

### Where the session starts, and why it stays alive

`claude-main` starts in `~/workspace`. Override it per-run:

```sh
CLAUDE_WORKDIR=~/some/project ./provision/server-bootstrap.sh
```

This has to be set explicitly: systemd defaults `WorkingDirectory` to `/` for
services, so without it the session — and everything you run in it — starts at
the filesystem root. `~/workspace` rather than `$HOME` keeps Claude Code's
read/write scope off your dotfiles, `~/.ssh` and everything else in the home
directory.

**The trust prompt matters here.** Claude Code asks "is this a project you
trust?" the first time it runs in a directory and requires an interactive
answer. systemd starts the session detached with nobody to answer, so claude
prints the prompt, gets no input, and exits — leaving an empty session. The
script pre-records the trust decision for `CLAUDE_WORKDIR` in `~/.claude.json`
(backing it up first) so this doesn't happen.

That file isn't a documented interface. If its format changes in an update the
pre-seeding silently stops working and the prompt comes back — the session
still survives thanks to the shell fallback below, you'd just answer once by
hand.

The unit is only half of it. `herdr-server.service` starts a server that owns
terminals but creates none; its `ExecStartPost` runs
[`herdr-main-workspace`](../dotfiles/dot_local/bin/executable_herdr-main-workspace),
which creates the `claude-main` workspace over herdr's socket API and starts
claude in it. That split is why the two steps are separate scripts.

There is no session-keeping wrapper on this path. herdr starts claude *into* a
pane's shell, so quitting or crashing claude drops back to that shell and the
workspace survives — the problem `claude-session` existed to solve under tmux
does not arise. (`claude-session` still ships, because the disabled
`claude-tmux.service` fallback still execs it.)

`agent start` also waits for claude to report itself ready for input, so a
failed start surfaces as a failed unit rather than as an empty session you
discover on attach.

### Getting claude back after you've quit it

Once claude exits, that window stays a shell — it does not relaunch by itself.
That's deliberate: auto-restarting would make a crash-looping claude
impossible to escape, and would fight you when you quit on purpose.

- **In that window:** run `claude`.
- **Reset the whole session** (recreates it running claude, discarding any
  windows and panes you've added):

  ```sh
  herdr-main-workspace                       # just restart claude in it
  sudo systemctl restart herdr-server.service # or reset the whole session
  ```

Unlike the old tmux unit, `systemctl is-active herdr-server` **is** meaningful:
`Type=exec` means the supervised process is the server itself, not a launcher
that exits. What it still cannot tell you is whether anything is running inside
the session — `verify-server.sh` asks herdr directly, and gets the agent's
lifecycle state (`idle`, `working`, `blocked`, `done`) rather than having to
walk a pane's process tree.

### Node.js / npx-based CLIs

The script installs Node.js (via NodeSource's apt repo — a system-wide LTS,
not nvm, since this is a single always-on box) and points npm's global
prefix at `~/.npm-global` so `npm install -g` needs no sudo. Both
`~/.local/bin` and `~/.npm-global/bin` are on `PATH` for every shell,
scripted or interactive (`dot_zshenv`), and the `herdr-server.service` unit.
That unit declares its environment explicitly for a second reason too: the
herdr server hands its own environment to every pane it spawns, so anything
inherited from whatever launched it ends up inside every agent.

The Codex CLI *used* to be installed this way for the same reason, but no
longer: its app-server daemon only starts from the copy OpenAI's own installer
manages at `~/.codex/packages/standalone/current/codex`, so an npm install
means no ChatGPT app. `provision/lib/codex.sh` installs the standalone build
and removes an npm-managed one if it finds it. Same CLI and same `~/.codex`
(auth included) either way — only the install mechanism differs.

This is what makes `npx`-based install CLIs usable directly in the
`claude-main` session, e.g. [`skills`](https://www.npmjs.com/package/skills)
for pulling a Claude Code skill from a GitHub repo:

```sh
npx skills add <owner>/<repo>
```

### Go

Installed from Go's own release tarball into `/usr/local/go`, pinned in
`server-bootstrap.sh` and checked against the sha256 that go.dev publishes for
that exact file. Ubuntu's `golang-go` is too far behind to be worth tracking,
and Go ships no apt repo of its own — so this is the one toolchain here that is
pinned rather than followed, and bumping it means editing `GO_VERSION`.

`go` and `gofmt` are symlinked into `/usr/local/bin`, which is already on PATH
for interactive shells and named explicitly by every systemd unit here, so
nothing else needs a new PATH entry. `~/go/bin` — where `go install` puts
binaries — is separate and handled by `40_path.sh`.

### Terraform

Installed from HashiCorp's apt repo (same pattern as `eza`'s repo add): the
script adds the repo's signing key and source list once, then apt tracks and
patches Terraform like everything else installed this way (Docker,
Tailscale, Node.js).

## 6. Manual: the second OpenVPN environment's config

Drop that environment's `.ovpn` file in as the OpenVPN client config. It
embeds a private key, so it must be root-owned and not world-readable:

```sh
sudo install -m 600 -o root -g root \
  /path/to/that-environment.ovpn /etc/openvpn/client/client-env.conf
```

Re-running `server-bootstrap.sh` also picks it up (and migrates it out of the
old `/opt/claude-env-vpn/config` location if it's still there).

The tunnel is **not** enabled at boot: that environment's identity is a
certificate shared with other machines and only one connection can be live at a
time, so connecting is always deliberate.

```sh
client-vpn up      # connect
client-vpn status  # unit state + tun0 + route count
client-vpn down    # disconnect, freeing the identity for another machine
```

That environment's DNS is applied automatically. It pushes a resolver and a
search domain, but OpenVPN on Linux only *logs* those — `openvpn-systemd-resolved`
plus a systemd drop-in (both set up by `server-bootstrap.sh`) is what hands them
to `systemd-resolved`. The failure mode if that's missing is a tunnel that looks
completely healthy — routes fine, `dig @<pushed-resolver> <name>` answers — while
every internal name fails. `client-vpn status` shows the resolver in use, and
`resolvectl status tun0` reporting `Current Scopes: none` is the tell.

The client lab's subnet, resolver and zone come from `~/.config/client-lab.env`
on the server, which is never committed (copy
`provision/client-lab.env.example`, `chmod 600`). Without it this step and the
split DNS below are skipped. The addresses used in this doc are stand-ins.

Other devices reach this network **through** the server rather than opening
their own connection (that identity only allows one live connection at a
time). `server-bootstrap.sh` sets that up: IP forwarding via
`/etc/sysctl.d/99-lab-routing.conf`, plus `lab-routing.service`, a oneshot that
runs `/usr/local/sbin/lab-routing-rules` to install a MASQUERADE on `tun0`,
`FORWARD` rules for `10.20.0.0/16` and the lab resolver `172.30.0.53`, and a
TCP MSS clamp on traffic entering the tunnel.

The MSS clamp is not optional decoration. `tun0`'s MTU is 1500 — the same as
the physical link — so a full-size segment plus OpenVPN's encapsulation exceeds
the real path MTU. Unclamped, the failure looks like anything but MTU: ping
works, DNS works, small requests work, and large transfers or HTTPS pages hang
forever. It uses `--set-mss 1350` rather than `--clamp-mss-to-pmtu`, because
clamping derives the value from the outgoing route's MTU — `tun0`'s 1500 —
which yields MSS 1460, exactly the value that blackholes.

Nothing is added to this box's routing table: both prefixes already sit inside
routes the tunnel installs. Only forwarding and NAT were missing.

**This does not go through `ufw`, on purpose.** ufw is installed here but
disabled (`ENABLED=no` in `/etc/ufw/ufw.conf`), which is easy to misread —
`systemctl is-active ufw` still says `active`, because the unit is a oneshot
that reads that flag and exits. While disabled ufw applies nothing, so
`before.rules` and `ufw route` rules are written but inert. Enabling it would
turn on `INPUT DROP` on a box only reachable over SSH/Tailscale/mosh, which is
a bigger decision than routing one subnet. If you ever do enable ufw, re-run
`systemctl restart lab-routing.service` afterwards — enabling ufw rebuilds the
filter table and drops these rules.

`verify-server.sh` checks all of it under "Lab subnet routing", asking the
kernel with `iptables -C` rather than trusting any config file — that is
exactly the failure the ufw attempt hid. Run it **as yourself, never under
`sudo`**: it inspects your shell, PATH and dotfiles, none of which root has,
and it now refuses to start as root. The checks that need root escalate on
their own and will ask for a password.

Names come from dnsmasq, which `server-bootstrap.sh` installs here listening on
**port 5300** with `server=/corp.example/172.30.0.53` and `no-resolv`, so it
forwards that one zone into the tunnel and is not an open resolver for
anything else. Clients point `/etc/resolver/corp.example` at this box instead of at
the lab resolver: on port 53 the queries were being DNAT'd by the gateway for
Teleport clients and answered by it, which reads as a broken route until you
notice the reply arrives faster than the real resolver could send it. Full
write-up in `docs/client-work-setup.md` §6.

### Adding a lab name the lab resolver doesn't have

Don't put it in `/etc/hosts`. dnsmasq runs with `no-hosts`, so an entry there
resolves on this box and nowhere else. Instead:

1. Add a line to `~/.config/client-lab.hosts` (local, never committed; see
   `provision/client-lab.hosts.example`), in `/etc/hosts` layout
   (`10.20.7.47   git.corp.example`). The name must be inside `corp.example`, and the
   address should be inside `10.20.0.0/16` so clients have a route to it.
2. Re-run `server-bootstrap.sh`. It renders each line as a `host-record=` in
   `/etc/dnsmasq.d/lab-split-dns.conf` and restarts dnsmasq.
3. Run `verify-server.sh`. It checks every record under "Split DNS for
   corp.example".

The clients need no change, since they already send all of `corp.example` here. To
remove a name, delete its line and re-run. The conf is regenerated, so nothing
stale is left behind.

The client side is manual and lives in `docs/client-work-setup.md` §6: a static
route for `10.20.0.0/16` on the UDM SE pointing at this box, and a
`/etc/resolver/corp.example` entry on the laptop.

## 7. Manual: confirm the UDM SE has no port 22 forward to WAN

In the UDM SE web UI, under port forwarding rules, confirm there is **no**
rule forwarding port 22 (or any port) to the server's LAN IP. This can't be
checked from the server itself — it has to be verified in the router's UI.
Re-check this after any UDM SE firmware upgrade, since upgrades occasionally
reset custom firewall/port-forward rules.

## 8. Manual: confirm sshd bindings survive an OS upgrade

After any `apt upgrade` that touches `openssh-server`, re-check:

```sh
sudo sshd -T | grep -i listenaddress
```

If it's reverted to binding all interfaces, re-run `server-bootstrap.sh` —
step 4's ssh logic is idempotent and will re-apply the drop-in.

An OS upgrade can also **switch ssh from `ssh.service` to socket
activation** (this is what changed in 22.10). If that happens, the old
`sshd_config` drop-in silently stops taking effect; re-running the bootstrap
script detects the new mechanism and configures `ssh.socket` instead. Always
verify with `sudo ss -tlnp | grep :22` rather than trusting `sshd -T`.

## 9. Manual: the Telegram bot (start sessions from your phone)

Optional. It exists so a phone can say "open Claude Code in
`~/workspace/whatever`" without SSH: the bot opens a herdr workspace running
`claude --remote-control`, and the conversation then happens in the
Claude app over Remote Control. The bot itself never relays messages — it
starts, lists and stops sessions, nothing else. That's the whole design
decision: Remote Control already gives the real session (tools, permission
prompts, full output), so a chat-shaped reimplementation would only be worse.

It does the same for Codex under the `/cx_` prefix, with the ChatGPT app in
place of the Claude app — see section 10 for the pairing that makes those
sessions visible.

**In the app:** message [@BotFather](https://t.me/BotFather) → `/newbot`,
follow the prompts, keep the token. The username must end in `bot`. Then open
`t.me/<username>` and press Start — a bot cannot message you first, so with no
message from you there is no chat id for anything to find.

**On the server**, everything else is one command:

```sh
TELEGRAM_BOT_TOKEN=123456:ABC... ./provision/telegram-bot-setup.sh
```

It checks the token against `getMe`, long-polls until your message arrives and
shows the chat id(s) it saw, asks you to confirm the allow-list, writes
`~/.secrets/telegram-bot` at `0600`, then enables and restarts the unit. Pass
the ids yourself with `TELEGRAM_ALLOWED_CHAT_IDS="123456789"` to skip the
polling. Re-run it to rotate the token or add an id; the old file is kept as
`~/.secrets/telegram-bot.bak`.

The token comes from the environment, not an argument, so it stays out of `ps`
and — if you prefix the command with a space — out of shell history. Leave it
unset and the script asks for it with echo off.

Two things the script handles that are easy to get wrong by hand: only one
client may long-poll a token at a time, so it stops the running bot first and
starts it again afterwards (otherwise `getUpdates` returns nothing or a 409
`Conflict`), and a webhook left set on the bot disables `getUpdates` entirely,
so it clears one if it finds one.

Optional, for command autocomplete in the app: BotFather → `/setcommands` →
pick the bot → paste (BotFather wants them **without** the leading slash):

```
cc_ls - directories in ~/workspace
cc_open - start Claude Code in a directory
cc_sessions - what is running now
cc_kill - stop a session
cx_ls - directories in ~/workspace
cx_open - start Codex in a directory
cx_sessions - what Codex sessions are running
cx_kill - stop a Codex session
help - all commands
```

If the unit does not exist yet — a first-ever setup, before the bootstrap has
run — the script writes the secrets file and says so; run
`./provision/server-bootstrap.sh` afterwards to create and enable it.

The bootstrap script writes the unit whether or not that file exists, but only
**enables** it once it does — an unconfigured bot would fail on start and
`Restart=always` would turn that into a permanent restart loop in the journal.

**The allow-list is the entire security model.** A bot token is a bearer
credential: anyone who learns it can message the bot, and Telegram has no
concept of a private bot. Messages from a chat id that isn't listed are dropped
with no reply — so a stranger who finds the bot can't even confirm it's live,
let alone run `claude-open` on this box. `verify-server.sh` fails if that
variable is empty. Treat losing the token as "someone can open Claude Code
sessions in `~/workspace`" and rotate it via BotFather.

**Commands.** They're namespaced by family — this bot is the phone entry point
to the server, not a Claude-only bot, so `/open` and `/ls` would be the wrong
names to burn on the first family that wanted them. Telegram command names
allow only `a-z`, `0-9` and `_`, hence `cc_`.

| Command | Does |
|---|---|
| `/cc_ls` | directories in `~/workspace`, marked if a session is running |
| `/cc_open <dir>` | start Claude Code there with Remote Control on; creates the directory if missing |
| `/cc_sessions` | what's running now, each directory with its session name |
| `/cc_kill <dir>` | stop a session (its conversation is gone); takes a `cc-…` name too |
| `/cx_ls` | same as `/cc_ls`, marked with running **Codex** sessions |
| `/cx_open <dir>` | start Codex there, attached to the app-server daemon; creates the directory if missing |
| `/cx_sessions` | Codex sessions running now |
| `/cx_kill <dir>` | stop a Codex session |
| `/help` | all families (global, unprefixed) |

The two families never see each other's sessions: `codex-open` labels its
herdr workspaces `codex:<dir>` and the bot filters on that prefix, so
`/cc_kill foo` cannot close the Codex session in `foo` (or the reverse), and
`/cc_ls` does not report `foo` as running because Codex is up in it.

Adding a family later means new handlers plus two lines — one in the
dispatcher's `case`, one in `bot_help` — and nothing existing gets renamed.

The `/cc_open` reply carries the session's `https://claude.ai/code/session_…`
link, so it's one tap from Telegram into the live session. That link is
scraped out of the Remote Control banner in the pane — there's no file or flag
that reports it — with `herdr pane read --lines 500`, because Claude Code
redraws as it works and the banner scrolls out of view within a minute or two.
If the scrape comes up empty the reply falls back to naming the session, which
is still findable in the app's Remote Control list.

The scrape strips indentation and joins the lines before matching, and that is
load-bearing rather than tidying: Claude Code hard-wraps that banner at the
pane's width, so the URL arrives split across two lines and a plain `grep`
returns a **truncated** link that looks perfectly valid. The tmux version got
away without this because a detached tmux session defaults to 80 columns and
the URL happened to fit.

Each session is a herdr **workspace** in the same server as `claude-main`,
labelled with the directory's path relative to `~/workspace`. That is the
substantive gain over tmux: these used to be sibling detached sessions you
could only visit one at a time, so phone-started work was invisible while you
were attached elsewhere. Now one `claude-attach` shows every one of them in the
sidebar with its live agent state.

The same directory always maps to the same label, which is what makes
`/cc_open` idempotent. Opening a directory that's already running reports it
rather than restarting, so a second tap from the phone can never destroy a live
conversation.

herdr labels are free text, so the mapping is the identity function — `a/b` is
`a/b`. Under tmux it could not be: tmux won't take `/`, `.` or `:` in a session
name, so paths were flattened to `-`, and that flattening was lossy in a
dangerous rather than ugly way — `a/b`, `a.b` and `a-b` all became `cc-a-b`, so
opening one would report another as already running and hand the phone a
session in the wrong directory, and `/cc_kill a-b` would kill whichever got
there first. The six-character path digest that defended against that is gone
with the problem.

One place the flattening survives: herdr **agent** names are constrained to
`[a-z][a-z0-9_-]{0,31}`, so `claude-open` still derives a sanitised name with a
digest for the agent itself. Nothing ever looks a session up by agent name — the
workspace label and the pane's cwd are what get matched — so a collision there
would cost nothing but a confusing label.

Only `claude-open` knows that mapping, and `claude-open --session-name <dir>`
prints it without creating or starting anything. The bot calls that for
`/cc_kill` and never derives a name itself — it used to, flattening `/` but
not `.`, which meant a directory with a dot in its name could be opened but
never killed. It still asks rather than assuming even now that the mapping is
trivial, because `claude-open` also does the path validation, so a hostile
argument from Telegram is rejected there instead of reaching herdr.

`/cc_ls` doesn't derive names at all: it marks a directory as running by
comparing each session's working directory, which is also how sessions on
nested paths show up in a listing that otherwise walks one level. Both `/cc_ls`
and `/cc_sessions` now report the agent's state — `idle`, `working`, `blocked`,
`done` — instead of a bare "running", which is the question you actually have
when checking on something from a phone. `claude-main` is filtered out of both:
it is not the bot's to list or to kill.

[`claude-open`](../dotfiles/dot_local/bin/executable_claude-open) is a normal
command, not bot-only plumbing — `ssh claude-server claude-open foo` does the
same thing. It takes the same trust-prompt precaution as the server bootstrap
([above](#where-the-session-starts-and-why-it-stays-alive)):
a directory Claude Code has never seen would otherwise stop on an interactive
"do you trust this folder?" that nobody is there to answer. It also refuses
anything outside `~/workspace`, including via symlink, because its argument
comes straight from a Telegram message.

Watch it work with `journalctl -u claude-telegram-bot -f`. Unauthorized
attempts are logged there with their chat id.

## 10. Manual: Codex from the ChatGPT app (pair this machine once)

The Codex counterpart of Claude Code's Remote Control, and it is shaped
differently in one way that decides everything else:

| | Claude Code | Codex |
|---|---|---|
| What is remote-controlled | one **session** (`claude --remote-control`) | the **machine** (one app-server daemon) |
| How the app finds it | a `claude.ai/code/session_…` link per session | the paired machine's session list |
| How a session joins | it is the session | `codex --remote unix://` attaches to the daemon |
| Set up | per session, automatic | once per machine, manual pairing |

So there is a daemon on this box (`codex-app-server.service`, written by
`provision/lib/codex.sh`), every session `codex-open` starts attaches to it,
and the ChatGPT app talks to the daemon rather than to any one session.

**Pair it** (once, and again only if you revoke it):

```sh
codex remote-control pair      # prints a short-lived code
```

Enter that code in the ChatGPT app. After that, `/cx_open <dir>` from Telegram
— or `codex-open <dir>` over SSH, or a plain `codex --remote unix://` in any
directory — shows up in the app's list.

**From a herdr pane on the server**, two shortcuts (`70_codex.sh`, server-only
because they run Codex locally):

| Alias | Runs | Gives you |
|---|---|---|
| `cx` | `codex --remote unix:// --cd "$PWD"` | Codex in the pane you are standing in |
| `cxo <dir>` | `codex-open <dir>` | a new herdr workspace with Codex in it, same as `/cx_open` |
| `cxs [query]` | `codex-sessions` | saved conversations, newest first, with ids |
| `cxrm [query]` | `codex-sessions --delete` | delete them (fzf picker with no query) |

**A session with no messages does not appear in the app.** The list is of
threads, not of processes, so a freshly started session — however correctly
attached — is invisible until you type the first prompt into it. From the
phone that reads exactly like pairing is broken. Send anything from the pane
(or from Telegram's `/cx_open` then a prompt in the pane) and it shows up.

**`--remote unix://` is the whole trick, and its absence is silent.** A plain
`codex` runs its own app-server in-process and talks to OpenAI directly: it
works perfectly on the server and the app never sees it. Nothing in either UI
says which kind of session you have. To tell them apart:

```sh
ss -xp | grep app-server-control     # one line per attached session
```

`codex-open` always passes the flag, so this only bites sessions started by
hand.

### Detaching is not stopping

A `--remote` session runs inside the daemon; the TUI is a view of it. So
`ctrl+c` (and closing the pane, and `/cx_kill`) **detaches** — Codex says so
itself:

```
Disconnected from this task. Any running work continues.
```

The three verbs, kept apart:

| Want | Do |
|---|---|
| leave, come back later | `ctrl+c`, then `codex resume <id>` (or pick it in the app) |
| stop a turn that is running | `codex agents`, select the task, and press the interrupt key its footer names |
| remove the conversation | `codex delete <id-or-name>` (`codex archive` to just hide it) |

`codex-sessions` (aliases `cxs` / `cxrm`) is the non-TUI way to do all of
this:

```sh
cxs                       # every saved session, newest first, with its id
cxs dev-environment       # only those matching a name, directory or id
cxrm                      # pick with fzf (multi-select), confirm, delete
cxrm <query>              # delete what matches, after confirming
cxrm --yes <query>        # no prompt, for scripts
```

It exists because `codex delete` is hard to drive by hand: non-interactively it
insists on `--force` **and a UUID** (a thread name only works down its
interactive path), and the only two places a UUID is shown are TUIs.

It reads the rollout files under `~/.codex/sessions/`, not
`~/.codex/session_index.jsonl` — the index looks authoritative and is not. It
is append-only, one line per rename, and it misses sessions outright: a
`codex exec` run writes a rollout and never appears in it. The index is
consulted only for display names. Deleting delegates to `codex delete --force`
rather than unlinking the file, so Codex cleans up its own sqlite history too.

**Interrupting is not removing, and the printed hint is not reliable.** On
disconnect Codex prints "Stop the current turn: run ... agents, select this
task, and press ctrl + x" — but that key is assembled from the resolved keymap
at print time (there is no `ctrl+x` string in the binary), and the picker's own
footer here reads `ctrl + r remove`. Interrupting also does nothing at all to
an idle session, which reads as "the key does not work". Prefer `codex delete`
over either key: same outcome, no dependence on which binding won.

This is the opposite of Claude Code here, where the session runs in the pane
and closing the workspace ends it — which is why `/cc_kill` and `/cx_kill` say
different things.

### When the app sees nothing

- **`Multi-factor authentication required` (HTTP 403)** on
  `codex remote-control start` or `pair`. Enrollment refuses accounts without
  MFA. Enable 2FA on the ChatGPT account, `codex login` again, then
  `codex app-server daemon bootstrap --remote-control`.
- **Sessions run but never appear.** Either the daemon is not enrolled
  (`codex remote-control start` reports it) or the session was started without
  `--remote unix://` (see above).
- **The daemon is gone after a reboot.** `codex app-server daemon bootstrap`
  leaves a bare process, not a service — `codex-app-server.service` is what
  brings it back, so check it is enabled.
- **`app server is running but is not managed by codex app-server daemon`.**
  The daemon is up, but Codex has disowned it, so `remote-control start`,
  `pair` and `daemon bootstrap` all refuse. Codex records the daemon in
  `~/.codex/app-server-daemon/app-server.pid` as a pid plus a wall-clock start
  time. It deletes that file when the start time no longer matches, and a
  clock step does that. At boot, NTP stepped this box's clock by about a second,
  20 seconds after the unit started the daemon. The unit now waits for NTP sync
  first. If it happens anyway, `sudo systemctl restart codex-app-server` fixes it,
  and a bootstrap re-run does the same when it detects the state.

### Codex's sandbox needs an AppArmor profile here

Codex runs every command it executes through bubblewrap, which needs to create
user namespaces. Ubuntu 24.04 forbids that to unconfined binaries
(`kernel.apparmor_restrict_unprivileged_userns=1`), and the failure names
neither AppArmor nor Codex:

```
bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted
```

Claude Code never hits this because it does not sandbox the commands it runs —
it runs them in the shell and gates them with permission prompts. Codex
sandboxes unconditionally instead, so the same box breaks for one and not the
other.

The bootstrap writes `/etc/apparmor.d/codex-bwrap` granting `userns` and loads
it. It names **two** binaries: Codex prefers a system `bwrap` on PATH and only
falls back to its bundled copy, and `/usr/bin/bwrap` is present here as a
dependency of the `code` package — so a profile covering only the bundled one
passes its own test while Codex still fails. The bundled path globs over the
release directory rather than following the `current` symlink, because AppArmor
matches the resolved path and Codex updates itself into a new directory.

What this grants is narrow: a program invoking bwrap may create user
namespaces. Anything able to call bwrap could already sandbox itself — that is
what bwrap is for — and every other unconfined binary stays restricted. The
blunt alternative, `kernel.apparmor_restrict_unprivileged_userns=0`, drops the
protection machine-wide and is deliberately not what this does.

Check it with:

```sh
codex sandbox -- /bin/true     # silence is a pass
```

## Dev session log

`~/second-brain` is a standalone, **private** git repo, pushed to a private
GitHub repo (`warroyo/second-brain`) via the `origin` remote. It is an Obsidian
vault — the same repo is cloned on both Macs and opened there, see
[client-personal-setup.md](client-personal-setup.md#3b-manual-the-second-brain-vault-in-obsidian)
— and its `entries/` folder is the dev log: short, curated notes from Claude
Code sessions across every project on this machine — decisions, pitfalls,
reusable commands, follow-ups. It's raw material for later blog posts and
skills, not a transcript dump. See `~/second-brain/README.md` for the vault
layout and the entry format.

The repo used to be `warroyo/dev-log` at `~/dev-log`. The writer and the
variable kept their names (`dev-log-entry`, `DEV_LOG_DIR`, `DEV_LOG_PITCHES`)
because the dev log is still what they are about; only where it lives changed.

The tooling lives **in the vault repo**, under `~/second-brain/.tools/`, not in
this one. The vault's README defines the layout and the frontmatter, and the
scripts enforce them; keeping both in one repo means they change in one commit
and cannot drift. `.tools/` is a dot-folder so Obsidian ignores it.

| In the vault | Is | Reaches Claude Code as |
|---|---|---|
| `.tools/skills/log-session/` | the `/log-session` skill — the only way entries get written | `~/.claude/skills/log-session` |
| `.tools/bin/dev-log-entry` | the shared writer it pipes to | `~/.local/bin/dev-log-entry` |
| `.tools/skills/second-brain/` | the skill for `topics/`, `notes/`, `inbox/` | `~/.claude/skills/second-brain` |
| `.tools/bin/vault-note` | its writer and linter | `~/.local/bin/vault-note` |
| `.tools/skills/rca/` | the `/rca` skill — root cause analyses in `rcas/`, written through `vault-note` | `~/.claude/skills/rca` |

What this repo does is make them available. `server-bootstrap.sh` clones the
vault and then calls `link_vault_tooling` (`provision/lib/repos.sh`), which
symlinks all four into place — the same mechanism as the `will-prose` skill.
Nothing manual, and safe to re-run: a link pointing elsewhere is repointed, a
real file in the way is left alone with a warning. Because they are symlinks
into the checkout, a change to a skill or script pushed from any machine is
live on the server at the next pull, with no bootstrap re-run.

Two consequences worth knowing:

- **They depend on the clone.** The vault is private and the bootstrap sets up
  no GitHub credentials, so on a fresh machine the first run warns, links
  nothing, and `/log-session` does not exist yet. `gh auth login`, re-run.
  `verify-server.sh` reports each missing link as a failure until then.
- **Role gating is the link, not chezmoi.** The Macs clone the vault too,
  `.tools/` included, but only the server bootstrap links it, and there is no
  Claude Code on the Macs to run it.

These were chezmoi-managed files in this repo until 2026-10-02
(`dot_local/bin/executable_dev-log-entry`, `dot_claude/commands/log-session.md`).
`/log-session` became a skill in the move; the old command file is listed in
`.chezmoiremove` so it cannot shadow it.

Usage: run `/log-session` (optionally with a note, e.g.
`/log-session remember the flaky DNS workaround`) at a natural stopping
point, or when Claude proactively suggests it per the `CLAUDE.md` priming
below. It drafts an entry from the conversation so far, derives the project
slug from the current repo's directory name, and pipes the entry to
`dev-log-entry`, which appends it to `entries/YYYY-MM-DD-<slug>-<session>.md`
(adding YAML frontmatter — `type`, `project`, `date`, `session` — when it
creates the file), commits, rebases onto `origin` and pushes — best-effort, so
a write never fails just because the box is offline. The rebase is there
because Obsidian on the Mac pushes to the same repo. Pushing relies on `gh` being authenticated
(`gh auth login`); the git credential helper for `github.com`/
`gist.github.com` is wired to `gh` in
[`dot_gitconfig.platform.tmpl`](../dotfiles/dot_gitconfig.platform.tmpl) so
non-interactive pushes work without a stored token.

A note in the global [`CLAUDE.md`](../dotfiles/dot_claude/CLAUDE.md) primes
every session to keep a running sense of what's worth keeping and
proactively suggest `/log-session` at a natural point — priming, not
automatic writing. An earlier version tried a `Stop`-hook safety net
instead, but Claude Code's `Stop` event fires once per *turn*, not once per
session, which doesn't map cleanly onto `claude-main` being an always-on
session that may never see a true "session end" — it would have fired
(and had to be debounced) dozens of times a day. `CLAUDE.md` guidance,
loaded automatically at the start of every session, does the same priming
job without an event/script to maintain.

### Notes in the vault

The dev log is one folder of the vault. The others — `topics/`, `notes/`,
`inbox/` — hold notes written by hand in Obsidian or by Claude Code on request,
and those get the same treatment as entries: one script that owns the folder,
the filename and the frontmatter, so a note written from any session in any
repo lands where Obsidian's queries expect it.

All three pieces live in the vault and are linked as described above:

- `vault-note` (`.tools/bin/vault-note`) has three
  subcommands. `new -k topic|note|inbox -t "Title"` creates a note with
  frontmatter (`type`, `created`, `tags`, `aliases`, optional `project`) and
  refuses to overwrite. `save <path>` lints, commits and pushes a note that was
  edited in place. `lint` checks the whole vault — frontmatter present, `type`
  matching the folder, kebab-case filenames, nothing at the root or in an
  unknown folder — and is read-only.
- The `second-brain` skill (`.tools/skills/second-brain/SKILL.md`) drives it: "make a note of that", "start a topic on X", "file my
  inbox". It decides the folder, checks for an existing topic before creating
  a duplicate, and keeps tasks out (those go to the backlog).
- `~/second-brain/CLAUDE.md`, in the vault repo, is the short version of the
  same rules for a session started inside the vault.

`inbox/` is exempt from the lint on purpose: it is where a note typed straight
into Obsidian lands (the vault's tracked `.obsidian/app.json` sets it as the
new-note folder), and it gets its frontmatter when it is filed.

`verify-server.sh` runs `vault-note lint` and warns on anything it finds.

## Backlog

A private, user-level GitHub Projects board holds the backlog — tech debt,
ideas, chores, anything else. It is a project rather than a repo on purpose:
repos here are each about one thing, and the backlog sits above all of them.
Items are draft items, so nothing needs a repo to live in, and a draft
converts to a real issue in any repo later if it grows a discussion.

An item is a topic, not a task: the individual things to do sit inside it as
a markdown checklist in the body. Small housekeeping (lab teardown, commit
reminders) stays off the board.

Five chezmoi-managed, server-only files, same shape as the dev log:

- [`backlog-add`](../dotfiles/dot_local/bin/executable_backlog-add) creates an
  item and sets its `Status`, `Priority`, `Kind` and `Area` fields.
- [`backlog-list`](../dotfiles/dot_local/bin/executable_backlog-list) reads
  the board in one GraphQL query, filtered by field or text.
- [`backlog-subtask`](../dotfiles/dot_local/bin/executable_backlog-subtask)
  appends a sub-task to a topic's checklist, or ticks one off.
- [`backlog-set`](../dotfiles/dot_local/bin/executable_backlog-set) changes
  an existing item's `Status`, `Priority`, `Kind` or `Area`.
- The [`backlog`](../dotfiles/dot_claude/skills/backlog/SKILL.md) skill drives
  all four: "add that to the backlog" becomes a topic or a new line in an existing
  topic's checklist, and "what's next" or "what's open for this repo" becomes
  a read.

Bulk changes need pacing. GitHub throttles bursts of project mutations long
before the hourly point budget is spent, and `gh project` subcommands are
expensive per call.

The script points at project number `3` under whoever `gh` is logged in as;
override with `BACKLOG_PROJECT` and `BACKLOG_OWNER`.

One manual step, once per machine: the default `gh` login does not carry the
`project` scope.

```sh
gh auth refresh -s project
```

On this headless box that runs the device flow — it prints a one-time code to
enter at <https://github.com/login/device> from any machine with a browser.

Views (board layout, grouping) and the built-in workflows are not reachable
through the API and have to be set up by hand in the web UI.

## Lab credentials

Lab logins expire. A `kubectl` session on the Supervisor lasts hours, so most
mornings start with `You must be logged in to the server`, and an agent that
hits it cannot type a password into the `vcf` prompt.

The logins live in one file, `~/.lab.env`, mode 600 and never in git: vCenter
(which is also the Supervisor login), the VCF Automation provider
administrator, and the API token of the VCF Automation tenant org. One file
in the home directory, so no repo has to be found first.

Three chezmoi-managed files, in
[`dotfiles/dot_claude/skills/lab-creds/`](../dotfiles/dot_claude/skills/lab-creds):

- [`lab.env.example`](../dotfiles/dot_claude/skills/lab-creds/lab.env.example)
  is the template. The hosts and usernames are filled in, the secrets are
  blank.
- [`refresh.sh`](../dotfiles/dot_claude/skills/lab-creds/executable_refresh.sh)
  checks the `sup` and `vcfa` contexts and logs back in to the one that
  has expired. It hands the secret to `vcf context refresh` in
  `VCF_CLI_VSPHERE_PASSWORD` or `VCF_CLI_VCFA_API_TOKEN`, which the CLI reads
  in place of its prompt.
- The [`lab-creds`](../dotfiles/dot_claude/skills/lab-creds/SKILL.md) skill
  triggers on the login errors, runs the script, and says how to reach the
  vCenter and VCF Automation APIs without printing a secret.

Manual, once per machine:

```sh
cp ~/.claude/skills/lab-creds/lab.env.example ~/.lab.env
chmod 600 ~/.lab.env
$EDITOR ~/.lab.env        # fill in the three secrets
~/.claude/skills/lab-creds/refresh.sh
```

Both contexts must already exist (`vcf context create`); the script refreshes
a login, it does not create one.

## GitHub repo conventions

The [`github-repo`](../dotfiles/dot_claude/skills/github-repo/SKILL.md) skill
holds how a personal repo is laid out and documented. The README has a badge
line, then Overview, How it works, Quick start and Repo structure, and nothing
else. Depth goes under `docs/` (architecture, decisions, FAQ, configuration,
upgrading, development). It has one status badge per workflow and a release
badge per release train.

It applies only to repos owned by the `warroyo` GitHub account. The skill
checks the remote's owner first and leaves shared orgs such as
`modern-apps-5` alone. The first repo laid out this way is
warroyo/platform-observability-addon.

## Verification: automated health check

```sh
./provision/verify-server.sh
```

Read-only, changes nothing, exits non-zero if anything FAILs. Checks tooling,
dotfiles (including that chezmoi-managed files haven't drifted, and that
`~/.ssh/config` is `0600`), tmux plugins, Tailscale, the ssh bindings
(flagging any wildcard bind or unbound LAN address), and the persistent
session — including asking herdr for the agent's state, and warning if
`claude-tmux.service` has been left enabled alongside it. Run it after a reboot
or an OS upgrade.

WARNs don't fail the run — an unconfigured second OpenVPN environment is
expected if you don't use it.

## Verification: reboot recovery

```sh
sudo reboot
```

After the server comes back up:

```sh
claude-attach
```

should show `claude` already running in `claude-main`, with no manual steps —
`herdr-server.service` starts the server on boot and its `ExecStartPost`
recreates the workspace.

herdr also restores its own layout on start and relaunches agents within a few
seconds — as the same conversations, not fresh ones, because the bootstrap
installs herdr's Claude Code integration. That writes
`~/.claude/hooks/herdr-agent-state.sh` plus a `SessionStart` hook in
`~/.claude/settings.json`, and it is what `session.resume_agents_on_restore`
needs to put the conversation itself back rather than just the process. It is
also what makes agent state (`idle`, `working`, `blocked`, `done`) come from
Claude Code's own lifecycle rather than from herdr reading the screen.

Worth knowing that this is **global**: every Claude Code session on the box
reads that settings file, including any started under tmux by hand. herdr owns
the hook file and overwrites it when the integration updates — custom hooks go
beside it, never inside it. It replaces what `tmux-continuum` used to do here.

Check it with `herdr integration status`.

The second OpenVPN environment is deliberately *not* restored by a reboot —
it is on-demand only, because its identity is shared with other machines.
Bring it back with `client-vpn up` when you need it.
