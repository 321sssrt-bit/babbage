#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SKILLS_DIR="$HOME/.agents/skills"
mkdir -p "$SKILLS_DIR"
SKILLS_DIR_REAL="$(cd "$SKILLS_DIR" && pwd -P)"

SKILLS=(babbage babbage-setup babbage-tickets babbage-cleanup babbage-retro)

TARGET_DIRS=("$SKILLS_DIR")
SEEN_REAL_DIRS=$'\n'"$SKILLS_DIR_REAL"$'\n'
EXTRA_TARGET_DIRS=()

add_extra_dir() {
  local candidate="$1"
  [ -d "$candidate" ] || return 0
  local real_dir
  real_dir="$(cd "$candidate" 2>/dev/null && pwd -P)" || return 0
  case "$SEEN_REAL_DIRS" in
    *$'\n'"$real_dir"$'\n'*)
      return 0
      ;;
  esac
  SEEN_REAL_DIRS="${SEEN_REAL_DIRS}${real_dir}"$'\n'
  EXTRA_TARGET_DIRS+=("$candidate")
}

for extra_dir in \
  "$HOME/.claude/skills" \
  "$HOME/.codex/skills" \
  "$HOME/.gemini/skills" \
  "$HOME/.gemini/config/skills" \
  "$HOME/.t3/userdata/providers/antigravity"/*/config/skills; do
  add_extra_dir "$extra_dir"
done

if [ -n "${BABBAGE_EXTRA_SKILL_DIRS:-}" ]; then
  rest_dirs="$BABBAGE_EXTRA_SKILL_DIRS:"
  while [ -n "$rest_dirs" ]; do
    extra_dir="${rest_dirs%%:*}"
    rest_dirs="${rest_dirs#*:}"
    [ -n "$extra_dir" ] && add_extra_dir "$extra_dir"
  done
fi

if [ "${#EXTRA_TARGET_DIRS[@]}" -gt 0 ]; then
  TARGET_DIRS+=("${EXTRA_TARGET_DIRS[@]}")
fi

check_target() {
  local dir="$1"
  local name="$2"
  local dest="$dir/$name"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    echo "ERROR: $dest already exists and is not a symlink; resolve conflict first." >&2
    exit 1
  fi
}

link_skill() {
  local dir="$1"
  local name="$2"
  local target="$3"
  local dest="$dir/$name"
  if [ -L "$dest" ]; then
    echo "Updating symlink $dest -> $target"
  else
    echo "Linking $dest -> $target"
  fi
  ln -sfn "$target" "$dest"
}

for dir in "${TARGET_DIRS[@]}"; do
  for skill in "${SKILLS[@]}"; do
    check_target "$dir" "$skill"
  done
done

for skill in "${SKILLS[@]}"; do
  link_skill "$SKILLS_DIR" "$skill" "$ROOT/$skill"
done

if [ "${#EXTRA_TARGET_DIRS[@]}" -gt 0 ]; then
  for dir in "${EXTRA_TARGET_DIRS[@]}"; do
    for skill in "${SKILLS[@]}"; do
      link_skill "$dir" "$skill" "$SKILLS_DIR/$skill"
    done
  done
fi

AGENTS_DIR="$(cd "$HOME/.agents" 2>/dev/null && pwd -P || printf '%s' "$HOME/.agents")"
case "$ROOT" in
  "$AGENTS_DIR"/*) ;;
  *)
    echo "NOTE: Installed from $ROOT (outside $HOME/.agents/); per ADR 0013, cross-provider sandboxes may require cloning directly at $HOME/.agents/babbage."
    ;;
esac

ROUTING_TABLE="${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md"
if [ ! -f "$ROUTING_TABLE" ]; then
  echo "INFO: No $ROUTING_TABLE found. Run /babbage-setup in T3 Code before dispatching."
fi
