# dev-environment

Two-layer setup, one repo:

1. **General terminal/editor defaults** — shell, Ghostty, tmux, VS
   Code, common CLI tools. Applies to every machine, work laptop included.
2. **Remote Claude Code** — a persistent, always-on Claude Code host on an
   Ubuntu server, reachable from a personal MacBook Air over Tailscale and
   from a work MacBook Pro over OpenVPN. The host half is the server alone;
   the client half (Rex for Mac, `claude-env` and friends, which only SSH) applies
   everywhere. **Claude Code is never installed on the work laptop** — it
   attaches to the session on the server instead. From a phone, Rex for iOS connects
   to the server over Tailscale SSH —
   [setup](docs/client-personal-setup.md#rex-for-ios). Codex sessions are
   driven from the ChatGPT app once this machine is paired —
   [setup](docs/server-setup.md#10-manual-codex-from-the-chatgpt-app-pair-this-machine-once).

Start with [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the full
picture, then follow the setup doc for whichever machine you're on.

## Quickstart by machine

| Machine | Bootstrap | Setup doc |
|---|---|---|
| Ubuntu server | `provision/server-bootstrap.sh` | [`docs/server-setup.md`](docs/server-setup.md) |
| Personal MacBook Air | `provision/client-personal-bootstrap.sh` | [`docs/client-personal-setup.md`](docs/client-personal-setup.md) |
| Work MacBook Pro | `provision/client-work-bootstrap.sh` | [`docs/client-work-setup.md`](docs/client-work-setup.md) |
| Lab target (any box agents SSH into) | `provision/lab-target-bootstrap.sh`, copied over and run there | [`docs/lab-access.md`](docs/lab-access.md) |
| Inference host (the model server) | lab target first, then `ansible/play inference` from the server | [`docs/inference-host.md`](docs/inference-host.md) |
| Local AI on the server (LiteLLM, Hermes) | part of `server-bootstrap.sh`, or `provision/local-ai-setup.sh` alone | [`docs/local-ai.md`](docs/local-ai.md) |
| Content curator on the server | part of `server-bootstrap.sh`, or `provision/content-curator-setup.sh` alone | [`docs/content-curator.md`](docs/content-curator.md) |
| Spanish tutor on the server | part of `server-bootstrap.sh`, or `provision/spanish-tutor-setup.sh` alone | [`docs/spanish-tutor.md`](docs/spanish-tutor.md) |
| Outfit picker on the server | part of `server-bootstrap.sh`, or `provision/outfit-picker-setup.sh` alone; backups: `provision/outfit-picker-backup-setup.sh` | [`docs/outfit-picker.md`](docs/outfit-picker.md) |
| Second-brain site on the server | part of `server-bootstrap.sh`, or `provision/second-brain-site-setup.sh` alone | [`docs/second-brain-site.md`](docs/second-brain-site.md) |
| CLI demo tools on the server | part of `server-bootstrap.sh`, or `provision/demo-tools-setup.sh` alone | [`docs/cli-demos.md`](docs/cli-demos.md) |
| Lab metrics (Grafana Cloud) | `provision/metrics-setup.sh` on the server, `ansible/play inference --tags metrics` for targets | [`docs/lab-metrics.md`](docs/lab-metrics.md) |

```sh
git clone <this-repo-url> ~/dev-environment
cd ~/dev-environment
./provision/<role>-bootstrap.sh
```

Every bootstrap script is idempotent — safe to re-run. Each ends by applying
the dotfiles with chezmoi, so a bootstrap run is the whole setup apart from
the interactive steps (Claude Code login, Codex login, Tailscale auth,
importing the OpenVPN profile).

On the server, check the result at any time with:

```sh
./provision/verify-server.sh    # read-only; non-zero exit if anything failed
```

## Layout

```
docs/         architecture + per-machine setup docs
provision/    one idempotent bootstrap script per machine role
policy/       tailnet policy file (tags and SSH rules), applied by hand
ansible/      playbooks for lab targets, run from the server with ansible/play
dotfiles/     single chezmoi source for all machines (layer 1 everywhere,
              layer 2's client half everywhere, its host half server-only)
  .chezmoidata.yaml    non-identifying defaults (role fallback, server host)
  .chezmoiignore.tmpl  the per-role exclusions (target paths!)
  dot_local/bin/       helper scripts -> ~/.local/bin (on PATH)
```

## Nothing to fill in first

Which layers a machine gets is decided by an explicit **role** that the
bootstrap script writes to `~/.config/chezmoi/chezmoi.toml` — there are no
hostnames or placeholders to edit before running it.

| Role | Set by | Gets |
|---|---|---|
| `server` | `server-bootstrap.sh` | General + Claude Code layer |
| `personal` | `client-personal-bootstrap.sh` | General + Claude Code layer |
| `work` | `client-work-bootstrap.sh` | General layer + the SSH clients that attach to the server |
| `restricted` | default when unset | Same as `work` |

The default is the most restrictive value, so this **fails closed**: a machine
that never declared a role never receives anything that installs or runs Claude
Code locally. It still gets `claude-env`/`claude-vscode`, which only SSH to the
server — see [what "restricted" restricts](docs/ARCHITECTURE.md#roles).

## What is deliberately not in this repo

No hostnames, no email address, no credentials. Machine-specific and
identifying values live outside git — `~/.zsh.local`, `~/.gitconfig.local`,
`~/.ssh/config.local`, `~/.secrets/*`. The bootstrap scripts seed the git
identity from whatever the machine already has, so applying these dotfiles
never silently changes commit attribution. See
[`docs/terminal-and-editor-defaults.md`](docs/terminal-and-editor-defaults.md#local-overrides--what-stays-out-of-the-repo).

## Testing

```sh
docker build -t dev-env-test .
docker run --rm -e ROLE=work dev-env-test     # also: server, personal, restricted
```

Applies the dotfiles twice in a clean container to prove they're idempotent,
then asserts each role's exclusions actually took effect. Note
`.chezmoiignore` patterns match **target** paths (`.local/bin/claude-session`),
not source paths — verify with `chezmoi ignored`.

## Docs index

- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — roles, rationale, the hard
  constraints this repo is built around, Definition of Done
- [`docs/terminal-and-editor-defaults.md`](docs/terminal-and-editor-defaults.md) — the general layer
- [`docs/rex-cheatsheet.md`](docs/rex-cheatsheet.md) — Superlogical Rex, which
  holds the agent sessions: where it lives, the commands, restarts
- [`docs/tmux-cheatsheet.md`](docs/tmux-cheatsheet.md) — tmux, still installed
  for ad-hoc use and as the way in when Rex is broken (`ca`)
- [`docs/blog-workflow.md`](docs/blog-workflow.md) — dev-log entry to published
  post, and the private/public boundary in the middle of it
- [`docs/cli-demos.md`](docs/cli-demos.md) — record a terminal demo as a video
  with demo-magic and asciinema
- [`docs/browser-demos.md`](docs/browser-demos.md) — record a browser demo on
  the personal Mac, with terminal parts from the server
- [`docs/server-setup.md`](docs/server-setup.md)
- [`docs/local-ai.md`](docs/local-ai.md) — LiteLLM gateway and Hermes Agent
  on the server, and `ask-qwen`
- [`docs/mcp-gateway.md`](docs/mcp-gateway.md) — LiteLLM as the MCP gateway:
  servers, per-key access, adding one
- [`docs/content-curator.md`](docs/content-curator.md) — the feed curator on
  the server
- [`docs/outfit-picker.md`](docs/outfit-picker.md) — the outfit picker web app:
  build from a pinned ref, home Wi-Fi and tailnet access, nightly encrypted
  backups to the NAS and Cloudflare R2
- [`docs/spanish-tutor.md`](docs/spanish-tutor.md) — the Spanish tutor web app:
  build from a pinned ref, `tailscale serve` on the tailnet, nightly backup
- [`docs/second-brain-site.md`](docs/second-brain-site.md) — the vault as a
  read-only Quartz site on the tailnet, synced from GitHub
- [`docs/client-personal-setup.md`](docs/client-personal-setup.md)
- [`docs/client-work-setup.md`](docs/client-work-setup.md)
