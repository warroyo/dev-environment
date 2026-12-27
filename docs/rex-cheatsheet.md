# Rex cheatsheet

[Superlogical Rex](https://www.superlogical.com/rex/docs) holds every agent
session on the server. It replaced herdr on 2026-12-27; see
[`ARCHITECTURE.md`](ARCHITECTURE.md#why-one-always-on-host). Rex is closed
source and the Linux server is a young release, so everything here is what the
docs say plus what this repo sets up, nothing more.

## Where things are

| Thing | Where |
|---|---|
| Server | `rex.service` + `rex.socket`, a systemd **user** unit on ubuntu-home, written by `rex server install`; lingering keeps it up with nobody logged in |
| Package | `rex` from Superlogical's apt repo, pinned and held (`REX_VERSION` in `provision/lib/rex.sh`) |
| Boot wake-up | `rex-wake.service`, ours: `rex server install` enables only `rex.socket`, so this connects to it at boot, which starts `rex.service` so sessions are restored and Claude conversations (Remote Control ones included) resume without waiting for a client |
| Our changes to the unit | a drop-in, `~/.config/systemd/user/rex.service.d/10-dev-environment.conf` |
| Config | `~/.config/rex/init.lua` (chezmoi, every machine; the resume rule is server only) |
| State and snapshots | `~/.local/state/rex` (saved command lines are plain text: nothing secret on an agent's command line) |
| Socket | `$XDG_RUNTIME_DIR/rex` |
| Logs | `journalctl --user -u rex` |
| Sessions | one per project, picked or created in the Rex app or with `claude-open <dir>`; nothing is created for you |

## Getting in

| From | How |
|---|---|
| Mac (personal or work) | Rex for Mac, **Add Remote Host**, `ssh://claude-server`. See [personal](client-personal-setup.md#rex-for-mac) and [work](client-work-setup.md#rex-for-mac) setup. |
| The server, in a shell | `rex ls`, `rex capture`, ... (no Rex terminal client exists on Linux) |
| iPhone | Rex for iOS, host `ssh://<user>@ubuntu-home`, Tailscale app on. See [personal setup](client-personal-setup.md#rex-for-ios). |
| Anything else (EliteBook, a borrowed terminal) | No Rex client. Use ssh and tmux, below. |

### When Rex is what is broken

There is no Linux or terminal client, so a running Rex session cannot be
attached from a plain terminal. ssh and tmux do not depend on Rex:

```sh
ca    # ssh to the server, into a tmux session called claude-escape
```

From a phone or a machine without the alias, ssh in and run
`tmux new-session -A -s claude-escape`. There, `claude --resume` in the
project's directory picks up a conversation. Close the Rex copy first if it is
still running, so that two processes do not write to one conversation.

## Opening agents

| Command | What it does |
|---|---|
| `claude-open <dir>` | A Rex session labelled `<dir>` (path relative to `~/workspace`) running `claude` with Remote Control. |
| `codex-open <dir>` | A Rex session labelled `cx-<dir>` running `codex` attached to the app-server daemon. |
| **Open Claude Project** (`cmd+shift+o`, or the command palette) | Pick a directory in the server's `~/workspace` and switch to its Rex session, creating it with Claude Code running if it does not exist. Defined in `~/.config/rex/init.lua` on every machine: the Mac app runs actions from its own copy, the iOS app from the server's. From a shell: `rex do claude_project dir=<dir>`. |
| `claude-env` (alias `ce`) | The `claude-env` session for the second VPN environment, without Remote Control. Works from a client too. |
| `claude-open --exec <dir>` | Run Claude in the current terminal with `claude-open`'s checks, trust pre-record and Remote Control name. What the action runs inside a new session. |

Opening the same directory twice reports the existing session instead of
starting a second agent. `--rex` is still accepted and changes nothing.

## The commands you actually use

Run on the server (`REX_AUTOSTART=0` is exported by the repo's scripts so that
no command starts a stray server; set it in an interactive shell if you want the
same safety).

| Command | What it does |
|---|---|
| `rex ls` / `rex ls --json` | List sessions. |
| `rex session inspect [S]` | A session and the clients attached to it. |
| `rex block ls -s S` | Blocks in a session. |
| `rex block inspect -s S LABEL [--json]` | One block, including its methods. The block is positional; there is no `-b` here. Exit 3 means not found. |
| `rex capture -s S -b LABEL --trim` | Print a terminal's screen and scrollback. `--unwrap` joins wrapped lines. |
| `rex send -s S -b LABEL 'text'` then `rex send-key -s S -b LABEL enter` | Type a prompt into an agent and submit it. `--submit` only exists from server 1.0.2-preview; 1.0.1 rejects it. |
| `rex send-key -b LABEL enter` | Press a key; `ctrl+c` interrupts. |
| `rex events -s S --json` | Stream events, one JSON object per line. |
| `rex wait -b LABEL` | Wait for the **program to exit**; it does not wait for "done". |
| `rex server status` | Version and state of the running server. |
| `rex config check` / `rex config reload` | Validate / apply `init.lua`, on the machine that owns the file. Rex does not watch it; the bootstraps reload it, a plain `chezmoi apply` does not. |
| `rex skill status` | Whether the agent skill and hooks are current. |

Targets (`-s`, `-b`) take an id, a label, a position, or at least four
characters of an id's end. An ambiguous target exits 3 and changes nothing.
Exit codes: 0 ok, 1 failed, 2 bad command line, 3 target not found or
ambiguous, 4 server unreachable, 130 interrupted.

Agent-to-agent waiting and prompting (one agent waiting on another's status,
typing into another agent's pane) is deliberately not built.

## Agent states

A program reports its own state with the Program Status Protocol (OSC 7501).
Rex shows it in the session picker and on tab headers.

| State | Meaning |
|---|---|
| `idle` | At rest, waiting for the next instruction. |
| `working` | Running. |
| `blocked` | Needs the user (`permission`, `question` or `auth`). |
| `done` | Finished something you have not looked at yet. |
| `error` | Failed and stopped. |

Claude Code reports through the hook `rex skill setup` installs. Codex needs
that hook approved **once** with `/hooks` inside Codex, and does not resume
after a server restart yet.

## Restarts and resume

- Restarting the server (`systemctl --user restart rex`) ends every program in
  every session. Sessions are restored; only programs with a resume rule come
  back. Claude Code does (`~/workspace` only, see `init.lua`); Codex does not.
- The bootstrap restarts the unit only when its files changed, and never from
  inside a Rex pane (Rex sets `REX_BLOCK` in every terminal; that is the test).
  Apply a pending restart by hand when detached.
- A package upgrade does not restart a personal server; it keeps running the
  old binary until it stops. `rex version` vs `rex server status` shows a
  mismatch. The package is held, so upgrades are a deliberate bump of
  `REX_VERSION`.

## Troubleshooting

| Symptom | Check |
|---|---|
| `rex -v` prints `(R)?ex` | Ubuntu's Perl package won. `apt-cache policy rex`; the Superlogical pin is `/etc/apt/preferences.d/rex`. |
| Panes cannot find `claude` | `echo $PATH` in a pane; the drop-in sets it explicitly. `rex` itself is put first by Rex (`REX_BIN_DIR`). |
| Agents show `CLAUDE_CODE_*` markers | A server was started by hand from inside a Claude Code session. Stop it and let systemd own it. |
| Sessions vanish at logout | `loginctl show-user $USER -p Linger`; must be `yes`. |
| Sessions missing after a reboot | `systemctl --user is-enabled rex-wake.service`; then `rex server logs` / `journalctl --user -u rex`. |
| Claude did not resume | `rex block call -b main program_resume_records`; the server log says why (`not_trusted`, `dir_gone`, ...). |
| Health at a glance | `provision/verify-server.sh`, the Rex section. |
