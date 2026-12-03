#!/bin/bash
# dangerous-command-guard.sh
# Denies irreversible shell operations and asks before destructive local ones.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always — decision is in JSON)
# Response format: hookSpecificOutput with hookEventName
#
# Claude Code entry (#1077). The rules live in the core guard,
# core/guards/dangerous-command-guard.sh, installed as
# ~/.claude/hooks/guards/dangerous-command-guard.sh; its header documents the
# decision tiers. This file reads the hook payload, sources the core guard into
# this process (no new process), and answers in Claude Code's JSON through the
# four verdict functions below.
#
# Side effects:
#   Writes one JSON line per deny or ask decision to
#   ${CLAUDE_LOG_DIR:-$HOME/.claude/logs}/dangerous-command-guard.log.
#   Allow decisions are not logged (#964); they were over 99% of the
#   entries.
#
# Allow-path output (issue #715): plain allows emit the minimal allow JSON
# with no additionalContext (pass-path context is token noise on every Bash
# call). Only the coarse-scan allow (degraded inspection warning) keeps
# additionalContext.
#
# Opt-in resolve mode (#1094), CLAUDE_GUARD_ASK_MODE=resolve: an ask with a
# remedy is answered deny, with the reason and the steps that remove the
# concern; an ask without one stays ask. When the installer's auto mode profile
# is on (CLAUDE_GUARD_AUTO_PROFILE=1) and the hook input reports
# permission_mode "auto", an ask without a remedy and an allow give no decision
# (logged as defer), so that the auto mode classifier judges the call. Unset or
# any other value: as before.

set -euo pipefail

LOG_DIR="${CLAUDE_LOG_DIR:-$HOME/.claude/logs}"
LOG_FILE="$LOG_DIR/dangerous-command-guard.log"

# Best-effort log writer. Never blocks the decision on logging failure.
log_decision() {
    local decision="$1"
    local reason="$2"
    local cmd="$3"
    mkdir -p "$LOG_DIR" 2>/dev/null || return 0
    local ts
    ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    # Use jq to produce a safely escaped JSON line when available;
    # fall back to a minimal manual escape if jq is missing.
    if command -v jq >/dev/null 2>&1; then
        jq -cn \
            --arg ts "$ts" \
            --arg d "$decision" \
            --arg r "$reason" \
            --arg c "$cmd" \
            '{ts:$ts, decision:$d, reason:$r, command:$c}' \
            >>"$LOG_FILE" 2>/dev/null || true
    else
        local esc_cmd esc_reason
        esc_cmd=${cmd//\\/\\\\}
        esc_cmd=${esc_cmd//\"/\\\"}
        esc_reason=${reason//\\/\\\\}
        esc_reason=${esc_reason//\"/\\\"}
        printf '{"ts":"%s","decision":"%s","reason":"%s","command":"%s"}\n' \
            "$ts" "$decision" "$esc_reason" "$esc_cmd" \
            >>"$LOG_FILE" 2>/dev/null || true
    fi
}

# Opt-in resolve mode (#1094): CLAUDE_GUARD_ASK_MODE=resolve, from the env
# block of settings.json. Unset or any other value keeps the asks. DCG_DEFER is
# 1 in resolve mode with the auto mode profile (CLAUDE_GUARD_AUTO_PROFILE=1)
# when the hook input reports permission_mode "auto".
DCG_RESOLVE=0
DCG_DEFER=0

deny_response() {
    local reason="$1"
    log_decision "deny" "$reason" "${CMD:-}"
    # Use jq so the JSON library handles all escaping (quotes, backslashes,
    # newlines, tabs, carriage returns, etc.). This closes the historical
    # injection class where a crafted reason string concatenated into the
    # heredoc could flip the decision (issue #567).
    jq -nc \
        --arg reason "$reason" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
    exit 0
}

ask_response() {
    # "ask" makes Claude Code prompt the user, who sees the reason in the
    # permission prompt (hooks reference, PreToolUse decision control).
    local reason="$1" remedy="${2:-}"
    # Resolve mode: an ask with a remedy is refused with the steps that remove
    # its concern; under auto mode an ask without one is left to the auto mode
    # classifier. Never an allow.
    if [ "${DCG_RESOLVE:-0}" = 1 ]; then
        if [ -n "$remedy" ]; then
            deny_response "${reason}"$'\n'"Resolve mode (CLAUDE_GUARD_ASK_MODE=resolve): the user is not asked to confirm this command. Do not ask them; remove the concern yourself, then run the command again. ${remedy}"
        fi
        if [ "${DCG_DEFER:-0}" = 1 ]; then
            log_decision "defer" "$reason" "${CMD:-}"
            exit 0
        fi
    fi
    log_decision "ask" "$reason" "${CMD:-}"
    jq -nc \
        --arg reason "$reason" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $reason}}'
    exit 0
}

allow_response() {
    # Plain allow is silent on stdout (issue #715) and not logged (#964).
    # In resolve mode under auto mode, no decision: an allow would skip the
    # auto mode classifier (#1094).
    [ "${DCG_DEFER:-0}" != 1 ] || exit 0
    jq -nc \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow"}}'
    exit 0
}

allow_with_context() {
    # Warning-class allow: the context has decision value for the model
    # (e.g. degraded coarse-scan inspection), so it stays on stdout under
    # additionalContext; permissionDecisionReason is reserved for deny/ask.
    local reason="$1"
    if [ "${DCG_DEFER:-0}" = 1 ]; then
        jq -nc \
            --arg reason "$reason" \
            '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $reason}}'
        exit 0
    fi
    jq -nc \
        --arg reason "$reason" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow", additionalContext: $reason}}'
    exit 0
}

INPUT=$(cat)

if [ -z "$INPUT" ]; then
    CMD=""
    deny_response "Failed to parse hook input — denying for safety (fail-closed)"
fi

# Capture jq's exit status without tripping set -e.
#
# A native Windows jq writes its output in text mode: under Git Bash or Cygwin
# every newline inside a value arrives as CR LF. A backslash-newline then
# reached the tokenizer as backslash, CR, newline, which is no continuation, so
# `rm \<newline>-rf /` was judged as two harmless halves (#1046). There sed
# takes the CR off each line end again, in one pass: a pattern substitution in
# bash needed 15 s for a 1 MB command, and a hook that times out is skipped.
# Elsewhere the value is read as before, with no extra process.
JQ_RC=0
case "${OSTYPE:-}" in
    msys*|cygwin*)
        _cr=$'\r'
        CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null | sed "s/${_cr}\$//") || JQ_RC=$?
        ;;
    *)
        CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || JQ_RC=$?
        ;;
esac

if [ "$JQ_RC" -ne 0 ]; then
    deny_response "Failed to parse hook input JSON — denying for safety (fail-closed)"
fi

if [ -z "$CMD" ]; then
    CMD="${CLAUDE_TOOL_INPUT:-}"
fi

# The mode field is read only in resolve mode, so the default path starts no
# extra process.
if [ "${CLAUDE_GUARD_ASK_MODE:-}" = "resolve" ]; then
    DCG_RESOLVE=1
    DCG_PERMISSION_MODE=$(echo "$INPUT" | jq -r '.permission_mode // empty | strings' 2>/dev/null || true)
    # A native Windows jq ends the value in CR (#1046).
    # Only with the profile: its classifyAllShell keeps an allow rule such as
    # Bash(git stash:*) from passing a deferred ask without the classifier.
    if [ "${DCG_PERMISSION_MODE%$'\r'}" = "auto" ] && [ "${CLAUDE_GUARD_AUTO_PROFILE:-}" = "1" ]; then
        DCG_DEFER=1
    fi
fi

# The work tree checks resolve paths against the session directory the hook
# input reports, falling back to the hook process directory.
HOOK_CWD=$(echo "$INPUT" | jq -r '.cwd // empty' 2>/dev/null || true)
# One line, so at most the CR before its newline is left (#1046).
case "${OSTYPE:-}" in msys*|cygwin*) HOOK_CWD=${HOOK_CWD%$_cr} ;; esac
[ -n "$HOOK_CWD" ] || HOOK_CWD="$PWD"

# The core guard: beside this file once installed (hooks/guards/), three levels
# up in the repository (core/guards/). Without it there is no verdict: deny.
case "${BASH_SOURCE[0]}" in
    */*) DCG_HOOK_DIR="${BASH_SOURCE[0]%/*}" ;;
    *) DCG_HOOK_DIR="." ;;
esac
DCG_CORE="$DCG_HOOK_DIR/guards/dangerous-command-guard.sh"
[ -f "$DCG_CORE" ] || DCG_CORE="$DCG_HOOK_DIR/../../../core/guards/dangerous-command-guard.sh"
if [ ! -f "$DCG_CORE" ]; then
    deny_response "dangerous-command-guard: core guard missing (looked in $DCG_HOOK_DIR/guards) - denying for safety (fail-closed)"
fi
# shellcheck source=../../../core/guards/dangerous-command-guard.sh
. "$DCG_CORE"

dcg_check "$CMD" "$HOOK_CWD"
