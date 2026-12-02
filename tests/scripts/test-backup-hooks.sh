#!/bin/bash
# test-backup-hooks.sh
# scripts/backup.sh and installed hook scripts (#1089): a backup run on a home
# with installed hooks copies no hook script into the repository and says so.
#
# The backup runs in a scratch copy of the scripts with a scratch HOME, so the
# working tree is not written. Each case names the defect it catches.
#
# Run: bash tests/scripts/test-backup-hooks.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/backup-hooks.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# A scratch "repository": backup.sh writes beside its own scripts/ directory.
REPO="$WORK/repo"
mkdir -p "$REPO/scripts/lib"
cp "$REPO_ROOT/scripts/backup.sh" "$REPO/scripts/"
cp "$REPO_ROOT/scripts/lib/safe-rm.sh" "$REPO/scripts/lib/"

# A home as the installer leaves it: entries, core guards and libraries.
H="$WORK/home"
mkdir -p "$H/.claude/hooks/guards" "$H/.claude/hooks/lib"
echo "# global" > "$H/.claude/CLAUDE.md"
echo "# edited by the user" > "$H/.claude/hooks/dangerous-command-guard.sh"
echo "# core" > "$H/.claude/hooks/guards/dangerous-command-guard.sh"
echo "# lib" > "$H/.claude/hooks/lib/tokenize-shell.sh"

# Type 1 (global only), keeping the timestamped backup ("n").
printf '1\nn\n' | HOME="$H" bash "$REPO/scripts/backup.sh" > "$OUT" 2>&1
RC=$?

echo "[backup.sh with installed hooks, timestamped backup kept]"
# Catches: the run failing once the hooks block is gone.
check "the backup run succeeds" '[ "$RC" -eq 0 ]'
# Catches: a control that passes because the global backup did not run at all.
check "CLAUDE.md is backed up" '[ -n "$(find "$REPO" -path "*/global/CLAUDE.md")" ]'
# Catches: hooks copied back into a directory nothing installs from.
check "no hooks directory is created in the backup" '[ -z "$(find "$REPO" -name hooks)" ]'
check "no hook script is copied anywhere in the backup" \
    '[ -z "$(find "$REPO" -name "dangerous-command-guard.sh" -o -name "tokenize-shell.sh")" ]'
# Catches: hooks dropped without telling the user where an edit belongs.
check "the output says hooks are not backed up" 'grep -q "Hook scripts are not backed up" "$OUT"'
check "the output names verify and the source directories" \
    'grep -q "verify.sh" "$OUT" && grep -q "adapters/claude/hooks" "$OUT" && grep -q "core/guards" "$OUT"'

# Type 1, replacing the stored backup ("y"). The exit code is not checked
# here: with no project files the project swap of the replace step fails on
# its own (#1091), after global/ has been replaced.
printf '1\ny\n' | HOME="$H" bash "$REPO/scripts/backup.sh" > "$OUT" 2>&1
echo "[backup.sh with installed hooks, stored backup replaced]"
check "global/ is replaced and holds CLAUDE.md" '[ -f "$REPO/global/CLAUDE.md" ]'
check "no global/hooks directory is created" '[ ! -e "$REPO/global/hooks" ]'

# A home without hooks: the notice is about installed hooks only.
H2="$WORK/home2"
mkdir -p "$H2/.claude"
echo "# global" > "$H2/.claude/CLAUDE.md"
printf '1\nn\n' | HOME="$H2" bash "$REPO/scripts/backup.sh" > "$OUT" 2>&1
echo "[backup.sh without installed hooks]"
check "no hook notice when no hooks are installed" '! grep -q "Hook scripts are not backed up" "$OUT"'

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
