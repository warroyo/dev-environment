---
name: hermes
description: Send a question and its input to the local Qwen model on the EVO-X2 to save Claude tokens, as a one-shot `ask-qwen` call with the input piped in. Use when Will says "hermes", "local model", "give this to the local model", "delegate this" or "run it locally", and offer it unprompted for high-input, low-output work whose input is already known: triaging a log or a cluster dump, summarizing documents, bulk extraction into a table. Not for coding (that stays with Claude and Codex), not for work where the model has to find its own input, and not for anything needing back-and-forth.
---

The model is `local-qwen`, reached through LiteLLM on `ubuntu-home`
(`http://127.0.0.1:4000/v1`). The design is in the dev-environment repo's
`docs/local-ai.md`.

Claude does not start or prompt Hermes Agent. Will talks to Hermes himself, on
Telegram or with `hermes` in a terminal, so suggest that when a job needs a
local model that finds its own input (SSH to hosts, follow leads, browse a docs
site). Otherwise do the job here.

The home lab and the client lab are not sensitive, so anything Claude may work
on may be sent to the local model.

## When it saves tokens

It pays off only when the model reads far more than it returns.

| Delegate | Keep |
|---|---|
| Triage 24h of llama-swap logs down to what matters | Anything where checking the answer means re-reading the source |
| Pick the problems out of a VKS cluster's events and pod states | Coding, reviews, design decisions |
| Summarize 50 docs into one page | Short jobs: asking would cost more than doing it |
| Pull every version number out of a set of files | Work needing several rounds of clarification |

Local models are wrong more often than Claude. Delegate work where a wrong
answer is cheap to spot, and spot-check it.

## ask-qwen

Pipe the input in from Bash; never read it into this session first, or
nothing is saved.

```bash
journalctl -u litellm --since -24h | ask-qwen -f - "List distinct errors, one line each, with a count"
kubectl get pods -A -o json | ask-qwen -q -s '{"type":"object","properties":{"failing":{"type":"array","items":{"type":"string"}}},"required":["failing"],"additionalProperties":false}' -f - "Which pods are not Running or Completed?"
ask-qwen -q -f docs/a.md -f docs/b.md "Every version number mentioned, as a markdown table"
```

- `-f -` reads stdin; nothing else does. `-f <file>` is repeatable.
- `-s <schema>` (a file or inline JSON) forces a JSON answer, so the result
  can be checked with `jq` before it is trusted.
- `-q` turns thinking off: use it for extraction, filtering and
  reformatting. Leave thinking on for triage that needs judgement; it is
  slow (minutes on a 30k-token log).
- Exit 4 means the input is over about 100k tokens: split it
  (`split -l`, one file per host, one namespace at a time) and run one call
  per chunk, then merge the answers yourself or with one more call. Requests
  run one at a time on the EVO-X2, so `xargs -P 2` at most.
- Exit 3 means the answer hit the `-n` cap; raise it or add `-q`.
- The first call after a model swap waits 1-2 minutes. That is not a hang.

Spot-check a claim or two before reporting.

## Checks when it fails

- `curl -s -m 5 http://127.0.0.1:4000/health/liveliness` answers if LiteLLM
  is up; `systemctl status litellm` and
  `docker compose -f ~/.local/share/litellm/compose.yaml logs --tail 50 litellm`
  if not.
- The first request after a model swap takes 1-2 minutes while llama-swap
  loads the model. That is not a hang.
