#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SKILLS_DIR="$HOME/.agents/skills"
mkdir -p "$SKILLS_DIR"
SEEN=$'\n'"$(cd "$SKILLS_DIR" && pwd -P)"$'\n'
SKILLS=(babbage babbage-setup babbage-tickets babbage-cleanup babbage-retro)
EXTRA=()

add_extra() {
  [ -d "$1" ] || return 0
  local r; r="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  case "$SEEN" in *$'\n'"$r"$'\n'*) return 0;; esac
  SEEN+="$r"$'\n'; EXTRA+=("$1")
}

for rel in .claude/skills .codex/skills .gemini/skills .gemini/config/skills; do add_extra "$HOME/$rel"; done
for d in "$HOME"/".t3/userdata/providers/antigravity"/*/config/skills; do add_extra "$d"; done
if [ -n "${BABBAGE_EXTRA_SKILL_DIRS:-}" ]; then
  rest_dirs="$BABBAGE_EXTRA_SKILL_DIRS:"
  while [ -n "$rest_dirs" ]; do
    d="${rest_dirs%%:*}"; rest_dirs="${rest_dirs#*:}"
    [ -n "$d" ] && add_extra "$d"
  done
fi

for dir in "$SKILLS_DIR" ${EXTRA[@]+"${EXTRA[@]}"}; do
  for s in "${SKILLS[@]}"; do
    dest="$dir/$s"
    if [ -e "$dest" ] && [ ! -L "$dest" ]; then
      echo "ERROR: $dest already exists and is not a symlink; resolve conflict first." >&2; exit 1
    fi
  done
done

link_skill() {
  if [ -L "$1" ]; then echo "Updating symlink $1 -> $2"; else echo "Linking $1 -> $2"; fi
  ln -sfn "$2" "$1"
}

for s in "${SKILLS[@]}"; do
  link_skill "$SKILLS_DIR/$s" "$ROOT/$s"
done
for dir in ${EXTRA[@]+"${EXTRA[@]}"}; do
  for s in "${SKILLS[@]}"; do link_skill "$dir/$s" "$SKILLS_DIR/$s"; done
done

AGENTS_DIR="$(cd "$HOME/.agents" 2>/dev/null && pwd -P || printf '%s' "$HOME/.agents")"
case "$ROOT" in "$AGENTS_DIR"/*) ;; *)
  echo "NOTE: Installed from $ROOT (outside $HOME/.agents/); per ADR 0013, cross-provider sandboxes may require cloning directly at $HOME/.agents/babbage.";;
esac
ROUTING_TABLE="${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md"
[ -f "$ROUTING_TABLE" ] || echo "INFO: No $ROUTING_TABLE found. Run /babbage-setup in T3 Code before dispatching."
