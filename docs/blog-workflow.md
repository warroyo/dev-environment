# Blog workflow: dev-log entry → published post

Turning raw session material in `~/second-brain` into a post on
[blog.warroyo.com](https://blog.warroyo.com/), without the agent writing the
prose and without the private log leaking into a public repo.

Server only. Everything here depends on Claude Code, which is installed on no
other machine — see [ARCHITECTURE.md](ARCHITECTURE.md#roles).

## The steps

Each one is triggered by hand. Nothing runs on a schedule or on its own.

| | Command | What it does |
|---|---|---|
| 1 | `/post-ideas` | Reads every dev-log entry, drops ones already claimed by a pitch, groups the rest, ranks them as post candidates |
| 2 | `/post-brief <slug>` | Builds the brief **and walks its redaction list with you.** The gate |
| 3 | `/post-scaffold <slug>` | Branch, front matter, headings, code blocks, `<!-- TODO -->` where prose goes |
| 4 | — | Cloudflare builds the branch; open the preview URL on your phone |
| 5 | `/post-dictate <slug>` | Walk the stubs section by section: a prompt per stub, you dictate, it checks accuracy, tidies only when asked, and shows the result |
| 6 | `/post-ship <slug>` | Re-scan for leaks, check front matter, images and the featured card, open the PR; merge and check the live URL when you say publish |

Steps 1–2 run anywhere on the server. Steps 3, 5 and 6 run inside
`~/workspace/warroyo-blog`.

## Why it is split across two repos

`~/second-brain` is private and deliberately unfiltered — internal command output,
cluster names, vendor detail, half-formed notes. `warroyo-blog` is public. The
two commands that read the log stay private; the two that only know Hugo are
committed to the blog repo itself.

| Piece | Lives in | Why there |
|---|---|---|
| `/post-ideas`, `/post-brief` | this repo, `dotfiles/dot_claude/commands/` | Read the private log. Role-gated to the server in `.chezmoiignore.tmpl` |
| `DEV_LOG_PITCHES` | this repo, `dotfiles/dot_zshenv` | Lets the public commands find the brief without hard-coding the private path |
| repo clones | this repo, `provision/lib/repos.sh` | Both repos are infrastructure, not incidental checkouts |
| `pitches/` staging | the `second-brain` repo | Private by construction |
| `/post-scaffold`, `/post-dictate`, `/post-ship`, `blog-style.md` | the `warroyo-blog` repo | Only know Hugo. Public is fine, and they travel with the site they describe |
| `will-prose` skill | its own private repo, cloned to `~/workspace/will-prose` and symlinked to `~/.claude/skills/will-prose` | Voice rules and a corpus of past posts. Available in every session, editable like any other repo |

**The brief is the only thing that crosses.** Nothing copies dev-log content
into the blog automatically. `/post-brief` flags every hostname, cluster name,
credential, customer name and unreleased feature it finds, proposes a
replacement for each, and will not mark the brief `pitched` until you have
answered all of them. `/post-ship` re-scans the finished post against that same
list, because step 5 is dictation and you can say something you shouldn't
publish.

## Why the prose is not written for you

`/post-scaffold` produces headings, code blocks copied **verbatim** from the
log, image placeholders, and one-line TODO stubs. It writes no sentences.

Step 5 is you talking. Open a session on the blog repo from the phone —
`claude-open warroyo-blog` over SSH from Rex for iOS, then the Remote Control
link into the Claude app — read a stub, say the paragraph. The rule in the blog repo's
`.claude/blog-style.md` is that your words go in as you said them, with
transcription artifacts fixed and nothing else touched. If a sentence is
unclear it gets a question, not a repair.

`/post-dictate` runs that loop one stub at a time. Two things it does beyond
placing words: it checks every claim against the brief and the lab and fixes
what's wrong (saying why), and it tidies only when you ask ("tidy", "verify and
tidy"). Either way it quotes the paragraphs as they now read, so you review the
text on the phone rather than a list of changes.

## Previews

Cloudflare Pages reports back to GitHub as a **check run** named
`Cloudflare Pages` — not a commit status and not a GitHub Action, so
`/commits/<sha>/status` and the `deployments` API are both empty and misleading.
The URL is in the check run's `output.summary`:

```bash
gh api "repos/warroyo/warroyo-blog/commits/$(git rev-parse HEAD)/check-runs" \
  --jq '.check_runs[]|select(.name=="Cloudflare Pages")|.output.summary' \
  | grep -oE 'https://[a-z0-9.-]+\.pages\.dev'
```

Two flavors, and the difference matters:

- **per-deployment** — `https://6221a8b3.warroyo-blog.pages.dev`, new hash every
  push
- **branch alias** — `https://post-<slug>.warroyo-blog.pages.dev`, stable for the
  life of the branch (Cloudflare turns the `/` in `post/<slug>` into `-`)

The branch alias is the tab you keep open on the phone and reload after each
dictated paragraph. `/post-scaffold` prints it.

Posts are scaffolded with `draft: false` on purpose: that is what makes them
render on the preview without `HUGO_BUILDDRAFTS` set in the Pages Preview
environment, and they still cannot reach production until the PR merges.

There is no local preview on the server — Hugo and Go are not installed there,
and `localhost:1313` is no use from a phone regardless.

## Setup

`server-bootstrap.sh` clones all three repos (`provision/lib/repos.sh`). It sets
up no GitHub credentials of its own, so on a fresh machine the private `second-brain`
and `will-prose` clones will fail with a warning rather than aborting the run —
run `gh auth login`, then re-run. `verify-server.sh` reports anything that did
not land.

`will-prose` is the one repo the bootstrap also *updates*: every run
fast-forwards it, but only when the tree is clean and on `main`, so an
in-progress edit to the skill is never touched. Between runs, pull it by hand:

```sh
git -C ~/workspace/will-prose pull --ff-only
```
