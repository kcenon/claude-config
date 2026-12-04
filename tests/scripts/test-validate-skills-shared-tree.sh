#!/usr/bin/env bash
# The one-level rule of the shared skill tree in scripts/validate_skills.sh and
# scripts/validate_skills.ps1 (#1080): every skill is core/skills/<name>/SKILL.md.
# Gemini CLI looks for SKILL.md and */SKILL.md only, so a deeper skill is never
# found there. Each case names the defect it catches. The PowerShell cases run
# when pwsh is on PATH.
# Run: bash tests/scripts/test-validate-skills-shared-tree.sh

set -uo pipefail

cd "$(dirname "$0")/../.." || exit 1
ROOT_DIR="$PWD"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/validate-skills-tree.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0

check() {
    local label="$1" expected="$2" actual="$3" out="$4" needle="${5:-}"
    if [ "$actual" -ne "$expected" ]; then
        FAIL=$((FAIL + 1))
        echo "  FAIL: $label (expected exit $expected, got $actual)"
        sed 's/^/      /' "$out" | grep -E 'core/skills|❌' | head -5
    elif [ -n "$needle" ] && ! grep -qF -- "$needle" "$out"; then
        FAIL=$((FAIL + 1))
        echo "  FAIL: $label (output does not name $needle)"
    else
        PASS=$((PASS + 1))
        echo "  PASS: $label"
    fi
}

skill() {
    mkdir -p "$(dirname "$1")"
    printf -- '---\nname: %s\ndescription: "A fixture skill for the shared tree depth check, long enough to pass the description length warning of the validator."\niso_class: none\n---\n\n# %s\n\nBody.\n' "$2" "$2" > "$1"
}

# A repository that validate_skills accepts apart from the case under test.
new_repo() {
    local repo="$WORK/$1"
    mkdir -p "$repo/scripts"
    cp "$ROOT_DIR/scripts/validate_skills.sh" "$ROOT_DIR/scripts/validate_skills.ps1" "$repo/scripts/"
    mkdir -p "$repo/adapters/claude/hooks/lib"
    cp "$ROOT_DIR/adapters/claude/hooks/lib/CommonHelpers.psm1" "$repo/adapters/claude/hooks/lib/"
    skill "$repo/plugin/skills/demo/SKILL.md" demo
    skill "$repo/core/skills/good/SKILL.md" good
    printf '%s\n' "$repo"
}

run_both() {
    local repo="$1" label="$2" expected="$3" needle="${4:-}" rc
    bash "$repo/scripts/validate_skills.sh" > "$WORK/out.txt" 2>&1; rc=$?
    check "$label (bash)" "$expected" "$rc" "$WORK/out.txt" "$needle"
    if command -v pwsh > /dev/null 2>&1; then
        pwsh -NoProfile -File "$repo/scripts/validate_skills.ps1" > "$WORK/out.txt" 2>&1; rc=$?
        check "$label (pwsh)" "$expected" "$rc" "$WORK/out.txt" "$needle"
    fi
}

echo "=== validate_skills: shared skill tree depth ==="

# Defect: the check rejects the layout it is meant to allow, so every pull
# request that touches a skill fails.
REPO="$(new_repo flat)"
run_both "$REPO" "a flat core/skills/<name>/SKILL.md passes" 0

# Defect: the old core/skills/_internal/<name>/ nesting is accepted, and the
# skill is missing on every tool that looks one level deep.
REPO="$(new_repo grouped)"
skill "$REPO/core/skills/_internal/inner/SKILL.md" inner
run_both "$REPO" "a skill in a group directory fails" 1 "core/skills/_internal/inner/SKILL.md"

# Defect: a skill inside another skill is accepted; the outer one has a
# SKILL.md, so a check of top-level directories alone would not see it.
REPO="$(new_repo inside)"
skill "$REPO/core/skills/good/extra/SKILL.md" extra
run_both "$REPO" "a skill inside a shared skill fails" 1 "core/skills/good/extra/SKILL.md"

command -v pwsh > /dev/null 2>&1 || echo "  NOTE: pwsh not on PATH; the PowerShell cases did not run"

echo ""
echo "  $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
