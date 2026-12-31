# Record a CLI demo

How to record a terminal demo on the server as a silent video, from a script
you can run again. No screen is captured: asciinema saves the terminal's text
with its timing, and the video is drawn from that.

| Step | Tool |
|---|---|
| Type and run the commands | [demo-magic](https://github.com/paxtonhare/demo-magic) (`demo-magic.sh`, needs `pv`) |
| Record the session to a `.cast` file | [asciinema](https://asciinema.org) |
| Draw the `.cast` as an MP4 | `demo-render`, which runs [agg](https://github.com/asciinema/agg) and `ffmpeg` |

This covers terminals only. For a demo with a browser in it, see
[`browser-demos.md`](browser-demos.md).

## Install

`server-bootstrap.sh` installs the tools. To install or update only them:

```sh
./provision/demo-tools-setup.sh
chezmoi apply ~/.local/bin/demo-{render,prelude.sh,terminal}
```

The versions are pinned in `provision/lib/demo-tools.sh`.

## 1. Write the demo

```bash
#!/usr/bin/env bash
# demo.sh [-n]
. demo-prelude.sh

scene pods "The pods are running"
pe "kubectl get pods"
hold 5
```

`demo-prelude.sh` loads demo-magic with this repo's look, and adds `scene` and
`hold`.

- `scene <name> [caption]` starts a part of the demo and types the caption. The
  name matters only to [browser demos](browser-demos.md), which cut by it.
- `pe` types a command and runs it for real. `p` only types it.
- `hold` gives the viewer time to read. It does nothing when you present live.
- The demo stops when a command fails.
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
