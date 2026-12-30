# Record a CLI demo

How to record a terminal demo on the server as a silent video, from a script
you can run again. No screen is captured: asciinema saves the terminal's text
with its timing, and the video is drawn from that.

| Step | Tool |
|---|---|
| Type and run the commands | [demo-magic](https://github.com/paxtonhare/demo-magic) (`demo-magic.sh`, needs `pv`) |
| Record the session to a `.cast` file | [asciinema](https://asciinema.org) |
| Draw the `.cast` as an MP4 | `demo-render`, which runs [agg](https://github.com/asciinema/agg) and `ffmpeg` |

This covers terminals only. A browser demo needs a screen recording.

## Install

`server-bootstrap.sh` installs the tools. To install or update only them:

```sh
./provision/demo-tools-setup.sh
chezmoi apply ~/.local/bin/demo-render
```

The versions are pinned in `provision/lib/demo-tools.sh`.

## 1. Write the demo

```bash
#!/usr/bin/env bash
# demo.sh [-n]
. demo-magic.sh
set -e
TYPE_SPEED=28
DEMO_PROMPT=$'\[\e[1;32m\]$\[\e[0m\] '
DEMO_COMMENT_COLOR=$'\e[1;36m'
DEMO_CMD_COLOR=
hold() { if $NO_WAIT; then sleep "$1"; fi; }

p  "# The pods are running"
pe "kubectl get pods"
hold 5
```

- `p` types a line without running it, for captions. `pe` types a command and
  runs it for real.
- `hold` gives the viewer time to read. It does nothing when you present live.
- `set -e` goes after the `.` line. It stops the demo when a command fails;
  demo-magic alone carries on.
- `-n` runs without waiting. Without it, the script waits for Enter, so the
  same file works for a live demo. `-d` turns the typing effect off.
- demo-magic replaces the shell's `wait` with its own function. Use
  `builtin wait` for background jobs.

## 2. Record it

```sh
asciinema rec --headless --window-size 104x26 --return -c './demo.sh -n' demo.cast
```

104x26 fills a 1080p frame at the size `demo-render` draws. `--return` passes
on the demo's exit code, so a failed take is not mistaken for a good one.

## 3. Render it

```sh
demo-render demo.cast              # writes demo.mp4
demo-render -i 3 -l 8 demo.cast    # cut waits to 3 s, hold the last frame 8 s
```

Rendering only reads the `.cast`. Change the waits as often as you like
without running the demo again, which matters when the demo changes something.

## Before you share it

- Log in before recording, and read the `.cast` for tokens, hostnames and
  other internal names. It is plain text.
- Don't run `asciinema upload` on a lab recording. It sends the file to
  asciinema.org.
