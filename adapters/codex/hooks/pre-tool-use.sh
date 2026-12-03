#!/bin/bash
# pre-tool-use.sh
# Codex CLI entry for the core guards (#1078).
# Hook Type: Codex PreToolUse, registered with the matcher "Bash"
# Exit codes: 0 allow (no output), 2 block (the reason on stderr)
#
# Reads the hook input Codex writes on stdin, runs the bash core guards of
# core/guards/ as CLIs on tool_input.command, and answers in the one contract
# Codex honours for a block: exit code 2 with a non-empty reason on stderr
# (docs/design/tool-neutral-layout.md, X4, X5). No JSON is written: Codex takes
# a JSON decision of "ask" as a failed hook and runs the command (X6, Run
# Results check 3).
#
# Verdicts, merged as Claude Code merges hooks (block > ask > allow):
#   allow  exit 0, nothing on stdout or stderr. A note a guard writes with an
#          allow (the coarse-scan note, a merge-gate diagnostic) is dropped.
#   block  exit 2, the guard's reason on stderr.
#   ask    exit 2, the guard's reason and a line saying that the user has to
#          run the command: a Codex hook cannot ask. An ask with a remedy
#          (#1094) has a line with the remedy before that one.
# A missing core guard, input that cannot be read, a guard that ends without a
# verdict, or any other end of this script exits 2 with a reason. No path
# exits 2 with empty stderr: Codex does not block on that (X5).
#
# Guards, as global/settings.json registers them for Claude Code on POSIX:
#   dangerous-command-guard  every Bash call
#   merge-gate-guard         a command that names "merge"; the guard applies its
#                            own gh pr merge test
# A tool call that is not Bash (apply_patch, an MCP tool) is allowed: it has
# no command string for the guards.
#
# Layout: the core guards sit in guards/ beside this file once installed
# (~/.codex/hooks/guards/), with their libraries in lib/ (~/.codex/hooks/lib/);
# in the repository they are found three levels up, in core/guards/.

set -uo pipefail

CPT_ASK_NOTE="A Codex hook cannot ask for approval, so this command was blocked. If it is intended, the user has to run it in their own terminal."
# Put before the remedy of an ask that has one (#1094).
CPT_REMEDY_NOTE="To go on without the user, remove the concern and run the command again:"
CPT_VERDICT_GIVEN=0

# cpt_block <reason>: answer block and end. An empty reason is replaced, never
# sent.
cpt_block() {
    local reason="${1:-}"
    [ -n "$reason" ] || reason="codex pre-tool-use: blocked without a reason (fail-closed)"
    CPT_VERDICT_GIVEN=1
    printf '%s\n' "$reason" >&2
    exit 2
}

cpt_allow() {
    CPT_VERDICT_GIVEN=1
    exit 0
}

# Any end that is not one of the two answers above is a block with a reason.
cpt_exit() {
    local rc=$?
    [ "$CPT_VERDICT_GIVEN" = 1 ] && exit "$rc"
    printf '%s\n' "codex pre-tool-use: the entry ended without a verdict (exit $rc), blocking (fail-closed)" >&2
    exit 2
}
trap cpt_exit EXIT

command -v jq > /dev/null 2>&1 \
    || cpt_block "codex pre-tool-use: jq not found, so the hook input cannot be read; blocking (fail-closed)"

INPUT="$(cat)"
[ -n "$INPUT" ] || cpt_block "codex pre-tool-use: no hook input on stdin, blocking (fail-closed)"

jq -e 'type == "object"' > /dev/null 2>&1 <<< "$INPUT" \
    || cpt_block "codex pre-tool-use: hook input is not a JSON object, blocking (fail-closed)"

TOOL_NAME="$(jq -r '.tool_name // "" | strings' <<< "$INPUT" 2> /dev/null)" || TOOL_NAME=""
if [ -n "$TOOL_NAME" ] && [ "$TOOL_NAME" != "Bash" ]; then
    cpt_allow
fi

if ! jq -e '.tool_input.command | type == "string"' > /dev/null 2>&1 <<< "$INPUT"; then
    cpt_block "codex pre-tool-use: a Bash call without a tool_input.command string, blocking (fail-closed)"
fi
CMD="$(jq -r '.tool_input.command' <<< "$INPUT" 2> /dev/null)" \
    || cpt_block "codex pre-tool-use: tool_input.command could not be read, blocking (fail-closed)"
CWD="$(jq -r '.cwd // "" | strings' <<< "$INPUT" 2> /dev/null)" || CWD=""
[ -n "$CWD" ] || CWD="$PWD"

case "${BASH_SOURCE[0]}" in
    */*) CPT_DIR="${BASH_SOURCE[0]%/*}" ;;
    *) CPT_DIR="." ;;
esac
CPT_GUARDS="$CPT_DIR/guards"
[ -f "$CPT_GUARDS/dangerous-command-guard.sh" ] || CPT_GUARDS="$CPT_DIR/../../../core/guards"

BLOCKS=()
ASKS=()
REMEDIES=()

# cpt_run <guard> <args...>: runs one core guard as a CLI and files its verdict.
cpt_run() {
    local name="$1" core err remedy rc=0
    shift
    core="$CPT_GUARDS/$name.sh"
    if [ ! -f "$core" ]; then
        BLOCKS+=("$name: core guard missing (looked in $CPT_DIR/guards), blocking (fail-closed)")
        return
    fi
    # stderr is the reason; stdout carries an allow note, which is dropped, or
    # the remedy of an ask (#1094), which is read by a second run on an ask
    # only, so that an allow costs no more than before.
    err="$(bash "$core" "$@" 2>&1 > /dev/null)" || rc=$?
    case "$rc" in
        0) ;;
        2) BLOCKS+=("${err:-$name: blocked without a reason (fail-closed)}") ;;
        3)
            ASKS+=("${err:-$name: asks without a reason}")
            remedy="$(bash "$core" "$@" 2> /dev/null)" || true
            [ -z "$remedy" ] || REMEDIES+=("$remedy")
            ;;
        *) BLOCKS+=("$name: ended with exit $rc and no verdict, blocking (fail-closed)${err:+: $err}") ;;
    esac
}

cpt_run dangerous-command-guard "$CMD" "$CWD"
case "$CMD" in
    *merge*) cpt_run merge-gate-guard "$CMD" ;;
esac

if [ "${#BLOCKS[@]}" -gt 0 ]; then
    cpt_block "$(printf '%s\n' "${BLOCKS[@]}")"
fi
if [ "${#ASKS[@]}" -gt 0 ]; then
    if [ "${#REMEDIES[@]}" -gt 0 ]; then
        cpt_block "$(printf '%s\n' "${ASKS[@]}" "$CPT_REMEDY_NOTE ${REMEDIES[*]}" "$CPT_ASK_NOTE")"
    fi
    cpt_block "$(printf '%s\n' "${ASKS[@]}" "$CPT_ASK_NOTE")"
fi
cpt_allow
