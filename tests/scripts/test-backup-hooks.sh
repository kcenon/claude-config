#!/bin/bash
# test-backup-hooks.sh
# scripts/backup.sh and installed hook scripts (#1089): a backup run on a home
# with installed hooks copies no hook script into the repository and says so.
# The replace step (#1091) overwrites only the files the backup holds and
# leaves every other repository file in place.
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

# new_repo <dir>: a scratch "repository"; backup.sh writes beside its own
# scripts/ directory. The replace step removes its temporary backup with
# safe_rm_rf, which deletes only under an allow-listed prefix, so a repository
# that is replaced into lives at <home>/claude_config_backup (the bootstrap
# default).
new_repo() {
    mkdir -p "$1/scripts/lib"
    cp "$REPO_ROOT/scripts/backup.sh" "$1/scripts/"
    cp "$REPO_ROOT/scripts/lib/safe-rm.sh" "$1/scripts/lib/"
}

# A home as the installer leaves it: entries, core guards and libraries.
H="$WORK/home"
REPO="$H/claude_config_backup"
new_repo "$REPO"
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

# Type 1, replacing the stored backup ("y").
printf '1\ny\n' | HOME="$H" bash "$REPO/scripts/backup.sh" > "$OUT" 2>&1
RC=$?
echo "[backup.sh with installed hooks, stored backup replaced]"
# Catches (#1091): the replace step failing on the empty project backup.
check "the replace run succeeds" '[ "$RC" -eq 0 ]'
check "global/ is replaced and holds CLAUDE.md" '[ -f "$REPO/global/CLAUDE.md" ]'
check "no global/hooks directory is created" '[ ! -e "$REPO/global/hooks" ]'

# A home without hooks: the notice is about installed hooks only.
H2="$WORK/home2"
mkdir -p "$H2/.claude"
echo "# global" > "$H2/.claude/CLAUDE.md"
printf '1\nn\n' | HOME="$H2" bash "$REPO/scripts/backup.sh" > "$OUT" 2>&1
echo "[backup.sh without installed hooks]"
check "no hook notice when no hooks are installed" '! grep -q "Hook scripts are not backed up" "$OUT"'

# ── Replace step (#1091) ─────────────────────────────────────────────
# The backup owns the files it copies: global/{CLAUDE.md, conversation-
# language.md, git-identity.md, token-management.md, settings.json},
# project/CLAUDE.md, project/.claude/{settings.json, rules/, reference/,
# skills/, commands/, agents/} and enterprise/{CLAUDE.md, rules/}. A replace
# overwrites those at the same path and deletes nothing.

# seeded_case <name>: a home with a global CLAUDE.md and, at
# <home>/claude_config_backup, a repository that already holds sources the
# backup does not own and an old copy of files it does own.
seeded_case() {
    C="$WORK/$1"
    mkdir -p "$C/.claude"
    echo "# global" > "$C/.claude/CLAUDE.md"
    R="$C/claude_config_backup"
    new_repo "$R"
    mkdir -p "$R/global/skills/demo" "$R/project/.claude/rules" "$R/enterprise/rules"
    echo "# old" > "$R/global/CLAUDE.md"
    echo "*.log" > "$R/global/.claudeignore"
    echo "# skill" > "$R/global/skills/demo/SKILL.md"
    echo "# old" > "$R/project/CLAUDE.md"
    echo "# agents" > "$R/project/AGENTS.md"
    echo "# kept" > "$R/project/.claude/rules/kept.md"
    echo "# enterprise" > "$R/enterprise/CLAUDE.md"
    echo "# policy" > "$R/enterprise/rules/policy.md"
}

seeded_case global-only
printf '1\ny\n' | HOME="$C" bash "$R/scripts/backup.sh" > "$OUT" 2>&1
RC=$?
echo "[backup.sh replace, global only]"
# Catches: the project swap failing on the empty project backup (cp of a
# project/* glob that matches nothing), which ended the run with exit 1.
check "the replace run succeeds" '[ "$RC" -eq 0 ]'
# Catches: a control that passes because global/ was not updated at all.
check "global/CLAUDE.md holds the new backup" 'grep -qx "# global" "$R/global/CLAUDE.md"'
# Catches: global/ replaced as a whole by the few files the backup holds.
check "global/.claudeignore is kept" '[ -f "$R/global/.claudeignore" ]'
check "global/skills is kept" '[ -f "$R/global/skills/demo/SKILL.md" ]'
# Catches: enterprise/ replaced by an empty rules/ on a run that backed up
# no enterprise file, and reported as updated.
check "enterprise/ is kept" '[ -f "$R/enterprise/CLAUDE.md" ] && [ -f "$R/enterprise/rules/policy.md" ]'
check "no enterprise update is reported" '! grep -q "Enterprise 백업 업데이트됨" "$OUT"'
# Catches: project/ touched or reported on a run that backed up no project
# file (the empty .claude/rules/ the script creates up front counted as content).
check "project/ is kept" '[ -f "$R/project/AGENTS.md" ] && grep -qx "# old" "$R/project/CLAUDE.md"'
check "no project update is reported" '! grep -q "프로젝트 백업 업데이트됨" "$OUT"'
# Catches: the temporary backup or a staging directory left behind.
check "no temporary or staging directory is left" \
    '[ -z "$(find "$R" -maxdepth 1 \( -name "backup_*" -o -name "*.new*" \))" ]'

seeded_case project-full
P="$C/proj"
mkdir -p "$P/.claude/rules"
echo "# project" > "$P/CLAUDE.md"
echo "# rule" > "$P/.claude/rules/new.md"
echo '{}' > "$P/.claude/settings.json"
printf '2\n%s\ny\n' "$P" | HOME="$C" bash "$R/scripts/backup.sh" > "$OUT" 2>&1
RC=$?
echo "[backup.sh replace, project with CLAUDE.md and .claude/]"
check "the replace run succeeds" '[ "$RC" -eq 0 ]'
check "project/CLAUDE.md holds the new backup" 'grep -qx "# project" "$R/project/CLAUDE.md"'
# Catches: the project/* glob that skips the .claude/ dot directory.
check "project/.claude/rules/new.md is stored" '[ -f "$R/project/.claude/rules/new.md" ]'
check "project/.claude/settings.json is stored" '[ -f "$R/project/.claude/settings.json" ]'
# Catches: project/ replaced as a whole by the backup.
check "project/AGENTS.md is kept" '[ -f "$R/project/AGENTS.md" ]'
check "a stored rule the project no longer has is kept" '[ -f "$R/project/.claude/rules/kept.md" ]'
# Catches: a project-only run that touches global/.
check "global/ is kept" 'grep -qx "# old" "$R/global/CLAUDE.md" && [ -f "$R/global/skills/demo/SKILL.md" ]'
check "the project update is reported" 'grep -q "프로젝트 백업 업데이트됨" "$OUT"'

seeded_case project-dot-only
P="$C/proj"
mkdir -p "$P/.claude/rules"
echo "# rule" > "$P/.claude/rules/new.md"
printf '2\n%s\ny\n' "$P" | HOME="$C" bash "$R/scripts/backup.sh" > "$OUT" 2>&1
RC=$?
echo "[backup.sh replace, project with .claude/ only]"
# Catches: a project backup that holds only the hidden .claude/ directory
# being treated as empty (backup.ps1 counted items without -Force), or
# failing on the project/* glob (backup.sh).
check "the replace run succeeds" '[ "$RC" -eq 0 ]'
check "project/.claude/rules/new.md is stored" '[ -f "$R/project/.claude/rules/new.md" ]'
check "the project update is reported" 'grep -q "프로젝트 백업 업데이트됨" "$OUT"'

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
