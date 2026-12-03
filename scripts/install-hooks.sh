#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

if git -C "$ROOT" config --get core.hooksPath >/dev/null 2>&1; then
  echo "Custom core.hooksPath detected; skipping hook installation to avoid affecting other repositories."
  exit 0
fi

HOOK_PATH="$(git -C "$ROOT" rev-parse --git-path hooks/pre-commit)"
case "$HOOK_PATH" in
  /*) ;;
  *) HOOK_PATH="$ROOT/$HOOK_PATH" ;;
esac
MARKER="# managed-by: scripts/install-hooks.sh"
mkdir -p "$(dirname "$HOOK_PATH")"

if [ -f "$HOOK_PATH" ] && ! grep -Fq "$MARKER" "$HOOK_PATH"; then
  echo "Preserving existing custom pre-commit hook at $HOOK_PATH; invoke scripts/check.sh from it manually if desired."
  exit 0
fi

cat >"$HOOK_PATH" <<'EOF'
#!/usr/bin/env bash
# managed-by: scripts/install-hooks.sh
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
exec "$ROOT/scripts/check.sh"
EOF

chmod +x "$HOOK_PATH"
echo "Installed pre-commit hook at $HOOK_PATH"
