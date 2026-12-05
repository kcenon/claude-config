#!/bin/bash
# test-install-guard-ask-mode.sh
# The guard ask mode of scripts/install.sh, bootstrap.sh and scripts/verify.sh
# (#1094), in a temporary HOME: nothing changes unless the mode is asked for,
# what resolve and auto write into ~/.claude/settings.json, that a reinstall
# keeps the installed mode and ask turns it off, that a user's own autoMode
# entries survive, and what verify reports.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-install-guard-ask-mode.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROFILE="$REPO_ROOT/global/settings.json"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-guard-ask-mode.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

new_home() { mkdir -p "$WORK/$1"; printf '%s\n' "$WORK/$1"; }

# run_install <home> <args...>: sets IRC. INSTALL_GUARD_ASK_MODE is unset
# unless the caller exports it for the call.
run_install() {
    local h="$1"
    shift
    IRC=0
    env -u CODEX_HOME HOME="$h" USERPROFILE="$h" PATH="$WORK/bin:$PATH" \
        AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" --type 1 --yes "$@" < /dev/null > "$OUT" 2>&1 || IRC=$?
}

# run_verify <home>: sets VRC.
run_verify() {
    VRC=0
    env -u CODEX_HOME HOME="$1" bash "$REPO_ROOT/scripts/verify.sh" > "$OUT" 2>&1 || VRC=$?
}

# js <home> <jq filter>: a value of the installed settings.json.
js() { jq -c "$2" "$1/.claude/settings.json" 2> /dev/null; }

mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/npm"
chmod +x "$WORK/bin/claude" "$WORK/bin/npm"

PROFILE_PERMISSIONS="$(jq -c '.permissions' "$PROFILE")"

echo "=== default: no mode asked for ==="
HA="$(new_home default)"
HB="$(new_home explicit-ask)"
run_install "$HA"
check "install without a mode exits 0" "[ '$IRC' = 0 ]"
run_install "$HB" --guard-ask-mode ask
# Defect: the default install writes the switch or the auto mode profile.
check "no CLAUDE_GUARD_ASK_MODE, no autoMode, the profile's permissions" \
    "[ \"\$(js '$HA' '.env.CLAUDE_GUARD_ASK_MODE')\" = null ] && [ \"\$(js '$HA' '.autoMode')\" = null ] && [ \"\$(js '$HA' '.permissions')\" = '$PROFILE_PERMISSIONS' ]"
# Defect: an explicit ask writes anything a default install does not.
check "--guard-ask-mode ask installs the same settings.json byte for byte" \
    "cmp -s '$HA/.claude/settings.json' '$HB/.claude/settings.json'"
run_verify "$HA"
check "verify passes and reports ask" "[ '$VRC' = 0 ] && grep -q 'guard ask mode: ask' '$OUT'"

echo ""
echo "=== resolve ==="
HR="$(new_home resolve)"
run_install "$HR" --guard-ask-mode resolve
check "install --guard-ask-mode resolve exits 0" "[ '$IRC' = 0 ]"
# Defect: the switch is not written, or resolve also turns auto mode on.
check "env.CLAUDE_GUARD_ASK_MODE is resolve, without the auto profile marker" \
    "[ \"\$(js '$HR' '.env.CLAUDE_GUARD_ASK_MODE')\" = '\"resolve\"' ] && [ \"\$(js '$HR' '.env.CLAUDE_GUARD_AUTO_PROFILE')\" = null ]"
check "permissions stay the profile's (auto mode stays disabled), no autoMode" \
    "[ \"\$(js '$HR' '.permissions')\" = '$PROFILE_PERMISSIONS' ] && [ \"\$(js '$HR' '.autoMode')\" = null ]"
check "the installer says the mode is on" "grep -q 'guard ask mode: resolve' '$OUT'"
run_verify "$HR"
# Defect: verify reports a resolve install as out of sync, or not as resolve.
check "verify passes and reports resolve" "[ '$VRC' = 0 ] && grep -q 'guard ask mode: resolve' '$OUT' && grep -q 'SYNC: settings.json' '$OUT'"

echo ""
echo "=== auto ==="
HU="$(new_home auto)"
mkdir -p "$HU/.claude"
# A user's own auto mode entries, from an earlier session.
printf '%s\n' '{"autoMode": {"environment": ["Source control: example.test/me"], "soft_deny": ["$defaults", "Never touch prod-db"]}}' > "$HU/.claude/settings.json"
run_install "$HU" --guard-ask-mode auto
check "install --guard-ask-mode auto exits 0" "[ '$IRC' = 0 ]"
# Defect: the profile does not turn auto mode on, or loosens bypass mode.
check "defaultMode auto, no disableAutoMode, bypass mode still disabled" \
    "[ \"\$(js '$HU' '.permissions.defaultMode')\" = '\"auto\"' ] && [ \"\$(js '$HU' '.permissions | has(\"disableAutoMode\")')\" = false ] && [ \"\$(js '$HU' '.permissions.disableBypassPermissionsMode')\" = '\"disable\"' ]"
# Defect: the entries cannot tell the profile is on, so they keep asking under
# auto mode, or a resolve install defers to the classifier without the profile.
check "env.CLAUDE_GUARD_ASK_MODE is resolve and env.CLAUDE_GUARD_AUTO_PROFILE is 1" \
    "[ \"\$(js '$HU' '.env.CLAUDE_GUARD_ASK_MODE')\" = '\"resolve\"' ] && [ \"\$(js '$HU' '.env.CLAUDE_GUARD_AUTO_PROFILE')\" = '\"1\"' ]"
# Defect: Bash allow rules such as Bash(git push:*) still pass a command
# without the classifier, or the built-in classifier rules are dropped.
check "classifyAllShell is true and soft_deny keeps \$defaults" \
    "[ \"\$(js '$HU' '.autoMode.classifyAllShell')\" = true ] && [ \"\$(js '$HU' '.autoMode.soft_deny | index(\"\$defaults\") != null')\" = true ]"
check "the guard's ask categories without a remedy are soft_deny rules" \
    "[ \"\$(js '$HU' '[.autoMode.soft_deny[] | select(startswith(\"Guard Ask - \"))] | length')\" = 4 ]"
# Defect: the user's own entries are lost.
check "the user's environment and soft_deny entries survive" \
    "[ \"\$(js '$HU' '.autoMode.environment')\" = '[\"Source control: example.test/me\"]' ] && [ \"\$(js '$HU' '.autoMode.soft_deny | index(\"Never touch prod-db\") != null')\" = true ]"
check "the allow and deny rules stay the profile's" \
    "[ \"\$(js '$HU' '.permissions.allow')\" = \"\$(jq -c '.permissions.allow' '$PROFILE')\" ] && [ \"\$(js '$HU' '.permissions.deny')\" = \"\$(jq -c '.permissions.deny' '$PROFILE')\" ]"
run_verify "$HU"
# Defect: verify compares an auto install with the plain profile and reports
# its permissions as a difference.
check "verify passes and reports auto" "[ '$VRC' = 0 ] && grep -q 'guard ask mode: auto' '$OUT' && grep -q 'SYNC: settings.json' '$OUT'"

cp "$HU/.claude/settings.json" "$WORK/auto.before"
run_install "$HU"
# Defect: a reinstall without the option silently drops the mode (permissions
# are repo-owned and replaced on every install) and leaves a half profile.
check "a reinstall without the option keeps auto, byte for byte" \
    "[ '$IRC' = 0 ] && cmp -s '$WORK/auto.before' '$HU/.claude/settings.json'"

run_install "$HU" --guard-ask-mode ask
# Defect: ask does not turn the mode off: the switch is carried over from the
# installed file as a machine-local env key, or auto mode stays on.
check "--guard-ask-mode ask removes the switch and restores the profile's permissions" \
    "[ '$IRC' = 0 ] && [ \"\$(js '$HU' '.env.CLAUDE_GUARD_ASK_MODE')\" = null ] && [ \"\$(js '$HU' '.env.CLAUDE_GUARD_AUTO_PROFILE')\" = null ] && [ \"\$(js '$HU' '.permissions')\" = '$PROFILE_PERMISSIONS' ]"
run_verify "$HU"
check "verify then reports ask" "[ '$VRC' = 0 ] && grep -q 'guard ask mode: ask' '$OUT'"

echo ""
echo "=== environment variable, invalid values, bootstrap ==="
HE="$(new_home env)"
INSTALL_GUARD_ASK_MODE=resolve run_install "$HE"
# Defect: INSTALL_GUARD_ASK_MODE is ignored.
check "INSTALL_GUARD_ASK_MODE=resolve works as the flag" "[ \"\$(js '$HE' '.env.CLAUDE_GUARD_ASK_MODE')\" = '\"resolve\"' ]"
cp "$HE/.claude/settings.json" "$WORK/env.before"
run_install "$HE" --guard-ask-mode yolo
# Defect: an unknown mode is accepted, or half written.
check "an unknown mode fails and leaves settings.json as it was" \
    "[ '$IRC' != 0 ] && grep -q 'must be ask, resolve or auto' '$OUT' && cmp -s '$WORK/env.before' '$HE/.claude/settings.json'"

HS="$(new_home bootstrap)"
RC=0
env HOME="$HS" USERPROFILE="$HS" INSTALL_DIR="$REPO_ROOT" AGENT_LANGUAGE=english CONTENT_LANGUAGE=english \
    FORCE_MODE=1 INSTALL_NPM=n CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE=global-install INSTALL_GUARD_ASK_MODE=auto \
    bash "$REPO_ROOT/bootstrap.sh" < /dev/null > "$OUT" 2>&1 || RC=$?
# Defect: bootstrap.sh ignores the mode, or writes a different profile.
check "bootstrap.sh with INSTALL_GUARD_ASK_MODE=auto writes the same mode" \
    "[ '$RC' = 0 ] && [ \"\$(js '$HS' '.permissions.defaultMode')\" = '\"auto\"' ] && [ \"\$(js '$HS' '.autoMode.classifyAllShell')\" = true ] && [ \"\$(js '$HS' '.env.CLAUDE_GUARD_ASK_MODE')\" = '\"resolve\"' ]"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
