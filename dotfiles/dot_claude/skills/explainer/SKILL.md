---
name: explainer
description: Build and maintain a visual, interactive explainer page for humans about complex work in progress - what is happening, how it works, what is known and how we know it, what is still open - with diagrams, step-through flows and side-by-side comparisons, kept in his second brain, read on the tailnet site, and kept current as the work moves. Use on /explainer, "write this up for me", "give me a writeup", "explain what's going on visually", "make an explainer", "I need the end-to-end picture", and to refresh one ("update the explainer", "update the writeup", "is the writeup current"). Also use when a finding changes something an existing explainer for this work says. Not for the dev log (log-session, written for agents), one failure's analysis (rca), a to-do plan (plan-artifact), a single diff or PR (explain-diff-html), or a text note or a one-off page for the vault (second-brain).
argument-hint: "[subject | update | list]"
---

An explainer is for Will, or someone he shows it to, coming back cold: after
a week away, or never having seen the work. It says what is true **now**. The
dev log keeps the history for agents; this page replaces what it got wrong.

One subject, one page, one address, updated in place. Never a second page for
the same subject.

An explainer is two files in the `~/second-brain` vault, both written through
`vault-note`, never with the Write tool:

- `attachments/<name>-explainer.html`: the page.
- `explainers/<slug>.md`: a short note that embeds it. This is what search, tags
  and backlinks find, and what the site lists under `explainers`.

The Quartz site on the tailnet serves both, about two minutes after a push.

## Which mode

1. Find what exists: `grep -H '^project:' ~/second-brain/explainers/*.md`. The
   filename and `project:` say what each one covers.
2. `list`: show title and address, those for the current project first. Stop.
3. One matches the subject or the current work: **update** it.
4. No match: **create** one.

## Create

### 1. Collect the facts

Use this session first, then the repo, the issue, and the related dev log
entries and topics in `~/second-brain`. For each statement the page will
make, know which of these it is:

| Status | Means |
|---|---|
| `tested` | We ran it and saw the result. Say what was run and when. |
| `told` | Someone or some doc says so. Name the source. |
| `inferred` | Follows from code or other facts, not observed. |
| `open` | Not known yet. |

Never raise a status to make the page read better. If a fact is cheap to
check and the page turns on it, check it.

### 2. Decide what the reader has to understand

Write down, for yourself, the two to four things Will was confused about or
would have to explain to someone else. Each gets one section and one visual.
His own questions in the conversation are the best source: "I'm missing the
end-to-end picture" means the end-to-end flow comes first.

Pick the visual by what it has to show:

| To show | Use |
|---|---|
| Something moving through several parts, in order | flow player |
| The same path under different conditions (works, blocked, attacked) | flow player with scenarios |
| Two designs, or before and after | compare |
| How objects refer to each other | static diagram |
| What we know and how | facts table |

If a sentence says it faster, write the sentence. Two good visuals beat six.

### 3. Write the page

```bash
d=<scratchpad>/explainer-<name>; mkdir -p "$d"
cp ~/.claude/skills/explainer/assets/page.html "$d/index.html"
```

Work on the copy. Replace every `{{...}}` and delete the sections that do not
apply. The markup for each
component is in `references/components.md`; read it before writing the body.
Leave the kit's `<style>` and `<script>` blocks alone unless a component is
missing, and then add it to the kit in the skill too.

Order: the short version, where it stands, then the explanation, then facts,
terms, and what changed. Someone who stops after the short version should
still have the right answer.

Writing:

- Plain full sentences, even in a session with a terse style. Explain a term
  the first time it appears, then use the same word for it every time.
- Use the real names, values and error text from the work. A label like
  "Token A" is fine if the page defines it, and next to the real thing.
- Each heading states the point, not the topic: "The gateway swaps the token",
  not "Token handling".
- Say what a limit or a risk means for him, not only that it exists.

**Never put a secret on the page**: no token, password, client secret or
private key, not even shortened or expired. Use the variable name. Client IDs
and hostnames are fine: the vault repo is private and the site is on the
tailnet only. See Sharing before it goes anywhere else.

### 4. Look at it, then save it

Take one screenshot at 1280px and one at 390px wide, and check: no sideways
page scroll, no overlapping diagram labels, every flow step highlights
something, both themes readable. Use a real browser:

```bash
google-chrome --headless=new --window-size=1280,2400 --screenshot="$d/shot.png" "file://$d/index.html"
```

Headless Chrome does not go below about 500px wide; for the phone size load
the page in a 390px iframe.

Then save the page, and a note that embeds it:

```bash
vault-note attach -n "<name> explainer" "$d/index.html"
vault-note new -k explainer -t "<Page title>" -g <subject tag> -p <project> <<'EOF'
Two or three sentences: the short version, in text, so that search finds it.

Updated 2026-12-22.

<a href="../attachments/<name>-explainer.html" data-router-ignore>Open full page</a>

<iframe src="../attachments/<name>-explainer.html" width="100%" height="700" style="border:0"></iframe>

Sources: [[2026-12-17-some-dev-log-entry]], [[a-topic]]
EOF
```

Link the dev log entries and topics the page rests on; leave the line out if
there are none. Give Will the address and one sentence on what the page covers.
The host is this machine's tailnet name:

```bash
echo "https://$(tailscale status --json | jq -r '.Self.DNSName | rtrimstr(".")')/attachments/<name>-explainer.html"
```

`vault-note` ignores a failed push, so check that the page is there before
saying it is up: `git -C ~/second-brain status -sb` must not say `ahead`.

## Update

The page is only worth having if it can be trusted, so an update is mostly
finding what is no longer true.

1. `git -C ~/second-brain pull --rebase --autostash`, then copy the page from
   `attachments/` to the scratchpad and work on that. The vault copy is the
   source, not your memory of it.
2. List what has changed since its last revision: this session, new commits,
   issue comments, dev log entries after that date.
3. Go through **every** facts row, flow, diagram, heading and open question,
   and ask whether each is still true. A wrong diagram is worse than a missing
   one: fix the drawing, not only the text beside it.
4. Rewrite in place so the page reads as if written today. No "UPDATE:" notes
   and no struck-out text in the body. What the page used to say goes in the
   What changed list, in one line: what we thought, what is true, what showed
   it.
5. Raise `data-rev` on `<html>` by one, set the updated date, and put
   `data-rev="<new>"` on each section and facts row whose meaning changed. The
   page then shows Will what is new since he last read it. Do not mark
   rewording.
6. Look at it again if a diagram changed. Then
   `vault-note attach -r -n "<name> explainer" "$d/index.html"`. The address stays
   the same. Correct the note's summary and date with the Edit tool, and
   `vault-note save` it.
7. Tell him what changed in meaning, in a sentence or two, with the link.

### When to update without being asked

If this session created or updated the page, and a result makes something on
it wrong or answers one of its open questions, update it once that piece of
work settles. Batch: one update per finding that settles, not one per command.
Do not create a page unasked; offer one in a line when Will asks for the same
thing to be explained a second time.

## Sharing

The site is reachable only on the tailnet. When Will wants to show a page to
someone else, make a copy as a Claude artifact, and only when he asks:

1. List what on the page they should perhaps not see: internal hostnames,
   client IDs, security holes that are still open, other people's words quoted
   from private messages. Take out what he says to.
2. Read the artifacts `guide` topic `pages`, add the `claude:search` meta tag it
   describes, and publish the copy with `publish_files` and `icon: "book"`. It
   starts private; he shares it from its page on claude.ai.
3. Add the artifact's link to the note, with the date of the copy. The copy does
   not follow the vault page: on a later update, say it is behind and ask
   whether to republish it.

## Pitfalls

- Keep `data-router-ignore` on the note's link. Without it Quartz swaps the page
  in without running its scripts: no step buttons, no contents list.
- Quartz does not refresh an open page. Reload it after an update.
- The page must stay self-contained: inline CSS and JS, fonts from the CDN. The
  Quartz site and an artifact both serve it as it is.
- Never put a page in `attachments/` without a note. Nothing would find it.
- The kit lives in each published page. Changing `assets/page.html` changes
  only new pages; to bring an old one up to date, copy the new `<style>` and
  `<script>` into it during its next update.
- The skill is managed by chezmoi: change it in `dev-environment` under
  `dotfiles/dot_claude/skills/explainer`, not in `~/.claude/skills`.
