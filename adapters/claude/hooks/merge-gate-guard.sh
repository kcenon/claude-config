#!/bin/bash
# merge-gate-guard.sh
# Blocks gh pr merge commands when any PR check is not passing.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always — decision is in JSON)
# Response format: hookSpecificOutput with hookEventName
#
# Claude Code entry (#1077). The rule lives in the core guard,
# core/guards/merge-gate-guard.sh, installed as
# ~/.claude/hooks/guards/merge-gate-guard.sh. This file reads the hook payload,
# sources the core guard into this process (no new process), and answers in
# Claude Code's JSON through the verdict functions below.
#
# Enforces the "ABSOLUTE CI GATE" rule from global/CLAUDE.md at the Bash
# tool boundary: a deterministic hook gate that catches drift in
# long-running batch workflows where the model occasionally rationalizes
# failing checks as "unrelated" or "infrastructure-only".
#
# Allow policy: every check must be in bucket "pass" or "skipping".
# Anything in bucket "fail", "pending", or "cancel" blocks the merge.
# The merge method (--squash, --merge, --rebase) is not checked here; the
# repository's merge settings decide it (#964).
#
# Fail policy: FAIL-OPEN on gh CLI errors. If gh is missing, unauthenticated,
# or the API call fails for any reason, the merge is allowed and a diagnostic
# is written to stderr. This prevents transient network issues from
# permanently blocking user work — the policy is "best-effort gate", not
# "hard-fail on tool unavailability". Server-side branch protection rules
# remain as the authoritative gate.
#
# Opt-in resolve mode (#1094), CLAUDE_GUARD_ASK_MODE=resolve with the
# installer's auto mode profile (CLAUDE_GUARD_AUTO_PROFILE=1): when the hook
# input reports permission_mode "auto", an allow gives no decision instead, so
# that the auto mode classifier judges the merge; an allow would skip it. A
# deny stays a deny.

set -euo pipefail

MGG_DEFER=0

# --- Response helpers ---
# Use jq -nc --arg reason ... so the JSON library handles all escaping
# (quotes, backslashes, newlines, tabs, carriage returns, etc.). This closes
# the historical injection class where a crafted reason string concatenated
# into the heredoc could flip the decision (issue #567 / sub-issue #579).
deny_response() {
    local reason="$1"
    jq -nc \
        --arg reason "$reason" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
    exit 0
}

allow_response() {
    [ "${MGG_DEFER:-0}" != 1 ] || exit 0
    jq -nc \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow"}}'
    exit 0
}

# allow_with_context <warning> — allow the merge but surface a warning to the
# model. Used only for the opt-in pending-timeout downgrade; the strict default
# path never reaches this.
allow_with_context() {
    local context="$1"
    if [ "${MGG_DEFER:-0}" = 1 ]; then
        jq -nc \
            --arg context "$context" \
            '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $context}}'
        exit 0
    fi
    jq -nc \
        --arg context "$context" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow", additionalContext: $context}}'
    exit 0
}

# --- Read input from stdin ---
INPUT=$(cat)

# Empty input: fail open — nothing to validate
if [ -z "$INPUT" ]; then
    allow_response
fi

if [ "${CLAUDE_GUARD_ASK_MODE:-}" = "resolve" ]; then
    MGG_PERMISSION_MODE=$(echo "$INPUT" | jq -r '.permission_mode // empty | strings' 2>/dev/null || true)
    if [ "${MGG_PERMISSION_MODE%$'\r'}" = "auto" ] && [ "${CLAUDE_GUARD_AUTO_PROFILE:-}" = "1" ]; then
        MGG_DEFER=1
    fi
fi

# A native Windows jq writes CR LF for every newline inside the command. Under
# Git Bash or Cygwin sed takes the CR off each line end again, as in
# dangerous-command-guard.sh (#1046).
case "${OSTYPE:-}" in
    msys*|cygwin*)
        _cr=$'\r'
        CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null | sed "s/${_cr}\$//") || CMD=""
        ;;
    *)
        CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || CMD=""
        ;;
esac
if [ -z "$CMD" ]; then
    CMD="${CLAUDE_TOOL_INPUT:-}"
fi

if [ -z "$CMD" ]; then
    allow_response
fi

# The core guard: beside this file once installed (hooks/guards/), three levels
# up in the repository (core/guards/). Without it the gate does not run; it
# fails open, as on a gh error, and says so to the model.
case "${BASH_SOURCE[0]}" in
    */*) MGG_HOOK_DIR="${BASH_SOURCE[0]%/*}" ;;
    *) MGG_HOOK_DIR="." ;;
esac
MGG_CORE="$MGG_HOOK_DIR/guards/merge-gate-guard.sh"
[ -f "$MGG_CORE" ] || MGG_CORE="$MGG_HOOK_DIR/../../../core/guards/merge-gate-guard.sh"
if [ ! -f "$MGG_CORE" ]; then
    allow_with_context "merge-gate-guard: core guard missing (looked in $MGG_HOOK_DIR/guards), so the CI gate did not run (fail-open). Check the PR's checks yourself before merging."
fi
# shellcheck source=../../../core/guards/merge-gate-guard.sh
. "$MGG_CORE"

mgg_check "$CMD"
