#!/bin/bash
# edit-guard-dispatcher.sh
# Runs the guards of the Edit|Write routing table on POSIX, as the twin of edit-guard-dispatcher.ps1.
# Hook Type: PreToolUse (Edit|Write)
# Exit codes: 0 (always - the decision travels in the JSON payload)
# Response format: hookSpecificOutput with hookEventName
# Fail policy: fail-open with a diagnostic, as memory-write-guard (#521)
#
# Why this exists (#1114): global/settings.windows.json registers the file
# channel as `pwsh -NoProfile -File ~/.claude/hooks/edit-guard-dispatcher.ps1`.
# claude-docker rewrites a pwsh hook command into the .sh of the same name
# when it mounts a Windows ~/.claude into a Linux container, where there is no
# pwsh (docs/CLAUDE_DOCKER_CONTRACT.md, invariant #3). Without this file the
# container reported a missing hook script and no file-channel guard ran.
# global/settings.json registers memory-write-guard.sh directly and never
# names this file, so on macOS and Linux installs it is deployed and unused.
#
# Same routing table and the same decisions as edit-guard-dispatcher.ps1:
#   - memory-write-guard, for Edit and Write on a path that contains
#     "memory-shared" (case-insensitive). The prefilter is coarser than the
#     guard's own gate, which re-checks the path; it only saves starting the
#     guard for ordinary edits.
#   - a deny or ask from a guard becomes a deny whose reason names the guard;
#     its additionalContext is passed on.
#   - empty or unparseable input, a missing guard script and a guard that
#     fails or answers nothing allow, with a note saying no guard decided.
#
# Bash 3.2 compatible (macOS default).

set -uo pipefail

HERE="${BASH_SOURCE[0]%/*}"
[ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE="."

emit() {
    # emit <allow|deny> <text>: the reason of a deny, the context of an allow.
    if [ "$1" = deny ]; then
        jq -nc --arg r "$2" \
            '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
    elif [ -n "$2" ]; then
        jq -nc --arg c "$2" \
            '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow", additionalContext: $c}}'
    else
        printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}'
    fi
    exit 0
}

# jq builds every response that carries text, so that a reason cannot change
# the decision (#567). Without it no guard can be run or answered for.
if ! command -v jq >/dev/null 2>&1; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","additionalContext":"edit-guard-dispatcher: jq not available - no file-channel guard ran (fail-open)"}}'
    exit 0
fi

INPUT="$(cat 2>/dev/null || true)"
if [ -z "$INPUT" ] || ! printf '%s' "$INPUT" | jq -e 'type == "object"' >/dev/null 2>&1; then
    emit allow 'edit-guard-dispatcher: failed to parse hook input - no file-channel guard ran (fail-open)'
fi

TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // "" | tostring' 2>/dev/null || true)"
FILE_PATH="$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // "" | tostring' 2>/dev/null || true)"

# Routing table. Add a guard here and in edit-guard-dispatcher.ps1 together;
# tests/scripts/test-windows-hooks-parity.sh reads the .ps1 table.
GUARDS=""
case "$TOOL_NAME" in
    Edit|Write)
        if printf '%s' "$FILE_PATH" | grep -qi 'memory-shared'; then
            GUARDS="memory-write-guard"
        fi
        ;;
esac

DENIES=""
CONTEXTS=""
NL=$'\n'
add_deny() { DENIES="${DENIES:+$DENIES$NL}$1"; }
add_context() { CONTEXTS="${CONTEXTS:+$CONTEXTS$NL}$1"; }

for g in $GUARDS; do
    script="$HERE/$g.sh"
    if [ ! -f "$script" ]; then
        add_context "[$g] guard script missing (fail-open)"
        continue
    fi
    rc=0
    out="$(printf '%s' "$INPUT" | bash "$script" 2>/dev/null)" || rc=$?
    # A guard may print incidental lines; the response, if any, is the last.
    last="$(printf '%s\n' "$out" | grep -v '^[[:space:]]*$' | tail -n 1)"
    decision="$(printf '%s' "$last" | jq -r '.hookSpecificOutput.permissionDecision // "" | tostring' 2>/dev/null || true)"
    if [ -z "$decision" ]; then
        add_context "[$g] guard failed (fail-open): exit $rc, no decision"
        continue
    fi
    reason="$(printf '%s' "$last" | jq -r '.hookSpecificOutput.permissionDecisionReason // "" | tostring' 2>/dev/null || true)"
    context="$(printf '%s' "$last" | jq -r '.hookSpecificOutput.additionalContext // "" | tostring' 2>/dev/null || true)"
    case "$decision" in
        deny|ask) add_deny "[$g] $reason" ;;
    esac
    [ -z "$context" ] || add_context "$context"
done

if [ -n "$DENIES" ]; then
    emit deny "$DENIES"
fi
emit allow "$CONTEXTS"
