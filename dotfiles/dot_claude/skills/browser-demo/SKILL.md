---
name: browser-demo
description: Record a repeatable, silent demo video that has a browser in it, on Will's personal Mac, with terminal parts run on ubuntu-home. Use when asked to record, script, fix or re-cut a browser or UI demo ("record this demo", "make a video of the Argo CD walkthrough", "re-cut the last take"), or to work with demo-take. Not for terminal-only demos, which are recorded on ubuntu-home (docs/cli-demos.md in dev-environment).
---

`demo-take` records the browser here and the terminal part on the server, and
cuts them together. Read `docs/browser-demos.md` in the dev-environment checkout
first: it has the file formats and the commands. If the checkout is not on this
Mac, read it with `gh api repos/warroyo/dev-environment/contents/docs/browser-demos.md --jq .content | base64 -d`.

## Making a demo

1. `demo-take new <name>` makes `~/workspace/browser-demos/<name>` from the
   example: a git repo with `takes/` ignored. Never edit or record in the
   example itself; chezmoi owns it.
2. Agree the scene list with Will before writing the scripts.
3. If a login is missing, run `demo-take login <urls>` and ask Will to log in.
4. Write the scripts. Wait for what the page shows, never for a fixed time.
   `hold` is only for reading time.
5. `demo-take check`, then `demo-take record`.
6. Look at the result before showing it. Pull stills and read them:
   `ffmpeg -i <video> -vf 'fps=1/3,scale=960:-1,tile=2x5' -frames:v 1 stills.png`.
   Check for blank pages, unreadable text, and names or tokens that should not
   be in a video.
7. For timing and order, edit `cut` and run `demo-take cut`. Do not record
   again for that.

## Rules

- Never ask for, read or print a password, cookie or token. Do not open the
  profile in `~/.local/state/demo-take`. Will does every login.
- Use the demo Chrome only for the pages the demo needs. It is logged in as
  Will.
- Rehearse read-only. A demo that merges, approves, syncs, deletes or changes
  anything needs Will's yes for that take, naming what it will change. A yes for
  one take is not a yes for the next.
- An approval that is Will's to give stays Will's: have the script wait for it
  on the page.
- If a take fails partway, the terminal part may still be running on the server.
  Say so, and ask before stopping it.
- Do no other lab work from this Mac. It belongs on ubuntu-home.
