#!/usr/bin/env bash
# Claude Code status line, managed by dev-environment (wired up in
# modify_settings.json). Claude Code pipes the session as JSON on stdin and
# shows whatever this prints. One line:
#
#   Opus 5.5 · dev-environment · main* · ctx 34% · $1.20 · [CAVEMAN]
#
# It runs on every refresh, so it stays cheap: one jq, one git, no network,
# no rex calls. Anything missing from the JSON is left out, not shown as 0.
set -u

input="$(cat)"

# Unit separator, not tab: read collapses runs of a whitespace IFS, so an
# empty field would shift every field after it.
IFS=$'\x1f' read -r model dir ctx cost < <(
  printf '%s' "$input" | jq -r '[
      (.model.display_name // ""),
      (.workspace.current_dir // .cwd // ""),
      ((.context_window.used_percentage // empty | floor | tostring) // ""),
      ((.cost.total_cost_usd // empty | . * 100 | round / 100 | tostring) // "")
    ] | join("\u001f")' 2>/dev/null
)

dim=$'\e[2m'; reset=$'\e[0m'; cyan=$'\e[36m'; yellow=$'\e[33m'; red=$'\e[31m'
parts=()

[ -n "${model:-}" ] && parts+=("${cyan}${model}${reset}")

if [ -n "${dir:-}" ]; then
  # Path under ~/workspace, the same name the Rex session carries.
  case "$dir" in
    "$HOME/workspace/"*) parts+=("${dir#"$HOME/workspace/"}") ;;
    "$HOME"*) parts+=("~${dir#"$HOME"}") ;;
    *) parts+=("$dir") ;;
  esac
  branch="$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null \
    || git -C "$dir" rev-parse --short HEAD 2>/dev/null)"
  if [ -n "$branch" ]; then
    # --no-optional-locks: never take index.lock out from under a running git.
    if [ -n "$(git --no-optional-locks -C "$dir" status --porcelain -uno 2>/dev/null | head -1)" ]; then
      branch="${branch}*"
    fi
    parts+=("${yellow}${branch}${reset}")
  fi
fi

if [ -n "${ctx:-}" ]; then
  color="$dim"
  [ "$ctx" -ge 60 ] && color="$yellow"
  [ "$ctx" -ge 85 ] && color="$red"
  parts+=("${color}ctx ${ctx}%${reset}")
fi

[ -n "${cost:-}" ] && parts+=("${dim}\$${cost}${reset}")

# The caveman plugin's badge. Its cache directory carries a version hash that
# changes on every plugin update, so find the current one instead of pinning
# a path (a pinned path is what left the status line blank after an update).
caveman="$(ls -t "$HOME"/.claude/plugins/cache/caveman/caveman/*/src/hooks/caveman-statusline.sh 2>/dev/null | head -1)"
if [ -n "$caveman" ]; then
  badge="$(printf '%s' "$input" | bash "$caveman" 2>/dev/null)"
  [ -n "$badge" ] && parts+=("$badge")
fi

out=""
for p in "${parts[@]}"; do
  out="${out:+$out ${dim}·${reset} }$p"
done
printf '%s\n' "$out"
