# Source this at the top of a demo script: demo-magic, with our look, waits and
# scenes. See docs/cli-demos.md in dev-environment.
#
#   scene <name> [caption]   start a scene, for demo-take to cut by
#   hold <seconds>           time to read; skipped when presenting live
. demo-magic.sh
TYPE_SPEED=${TYPE_SPEED:+28}
DEMO_PROMPT=$'\[\e[1;32m\]$\[\e[0m\] '
DEMO_COMMENT_COLOR=$'\e[1;36m'
DEMO_CMD_COLOR=

hold() { if $NO_WAIT; then sleep "$1"; fi; }

scene() {
  if [ -n "${DEMO_SCENES:-}" ]; then echo "$(date +%s.%N) $1" >>"$DEMO_SCENES"; fi
  if [ -n "${2:-}" ]; then p "# $2"; fi
}

# demo-magic carries on after a failed command. A recording should not.
set -e
