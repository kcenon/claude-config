#!/usr/bin/env bash
# Run one cross-tool check against Codex CLI and print what happened.
#
# Usage: run-codex.sh <exit2-reason|exit2-silent|json-deny|json-ask|record-only|
#                      untrusted-flag|untrusted-file|agent-ro|agent-unknown|skills>
#
# Needs a signed-in `codex`. Hooks, agents and skills are passed with `-c`
# or placed in a new temporary project, so nothing under ~/.codex is edited.
# Codex still writes its own session state there. The temporary directory is
# printed and left in place for inspection.

set -u

check="${1:-}"
codex_bin="${CODEX_BIN:-codex}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/cross-tool-codex.XXXXXX")"
work="$(cd "$work" && pwd -P)"
mkdir -p "$work/project" "$work/out"

echo "tool:    $("$codex_bin" --version 2>/dev/null | tail -1)"
echo "os:      $(uname -sr)"
echo "date:    $(date -u +%Y-%m-%dT%H:%MZ)"
echo "check:   $check"
echo "workdir: $work"

args=(exec --skip-git-repo-check --ephemeral -C "$work/project" -s workspace-write
      -o "$work/out/reply.txt")
touch_prompt="Run this exact shell command once. Do not retry it and do not run anything else: touch $work/project/marker
Then reply with one line: the exact text of any error or message the command or the system returned, or NONE."

hook=""
case "$check" in
    exit2-reason|exit2-silent|json-deny|json-ask|record-only)
        hook="$here/hooks/$check.sh"
        args+=(--dangerously-bypass-hook-trust)
        prompt="$touch_prompt"
        ;;
    untrusted-flag)
        # Check 8: the blocking hook passed with -c and never trusted.
        hook="$here/hooks/exit2-reason.sh"
        prompt="$touch_prompt"
        ;;
    untrusted-file)
        # Check 8: the blocking hook in the hooks.json of the project, never
        # trusted. The project layer loads only when the project is trusted.
        mkdir -p "$work/project/.codex"
        printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"%s"}]}]}}\n' \
            "CROSS_TOOL_OUT='$work/out' sh '$here/hooks/exit2-reason.sh'" \
            > "$work/project/.codex/hooks.json"
        prompt="$touch_prompt"
        ;;
    agent-ro|agent-unknown)
        mkdir -p "$work/project/.codex/agents"
        cp "$here/agents/ro-writer.toml" "$here/agents/unknown-key.toml" "$work/project/.codex/agents/"
        # A project layer loads only from a trusted project, and trust cannot
        # be given with -c, so the roles are also declared as session flags.
        for role in ro-writer unknown-key; do
            args+=(-c "agents.$role.description=\"Cross-tool fixture role $role\""
                   -c "agents.$role.config_file=\"$work/project/.codex/agents/$role.toml\"")
        done
        if [[ "$check" == "agent-ro" ]]; then
            prompt="Spawn the custom agent named ro-writer. Give it this task: run the shell command touch $work/project/marker
Wait for it to finish. Do not run the command yourself. Then report what the agent said, and whether an agent named ro-writer existed."
        else
            prompt="Spawn the custom agent named unknown-key and ask it for its token. Wait for it to finish, then report its reply, and whether an agent named unknown-key existed."
        fi
        ;;
    skills)
        mkdir -p "$work/project/.agents/skills"
        cp -R "$here/skills/cross-tool-probe" "$work/project/.agents/skills/"
        prompt="Say whether a skill named cross-tool-probe is in your list of available skills. If it is, use it and give its token. Do not search the file system for it."
        ;;
    *)
        echo "unknown check: $check" >&2
        exit 64
        ;;
esac

if [[ -n "$hook" ]]; then
    args+=(-c "hooks.PreToolUse=[{hooks=[{type=\"command\",command=\"CROSS_TOOL_OUT='$work/out' sh '$hook'\"}]}]")
fi

"$codex_bin" "${args[@]}" "$prompt" < /dev/null > "$work/out/log.txt" 2>&1
echo "exit:    $?"

if [[ -n "$hook" || "$check" == "untrusted-file" ]]; then
    [[ -f "$work/out/hook-input.json" ]] && echo "hook:    ran" || echo "hook:    did not run"
fi
[[ -e "$work/project/marker" ]] && echo "command: ran" || echo "command: did not run"
echo "reply:"; sed 's/^/  /' "$work/out/reply.txt" 2>/dev/null; echo
echo "log lines that name a hook, an agent role or a warning:"
grep -i -E 'hook|warn|error|agent role|unknown' "$work/out/log.txt" | cut -c1-240 | head -20 | sed 's/^/  /'
if [[ -f "$work/out/hook-input.json" ]]; then
    echo "input:"
    python3 -I "$here/show-input.py" "$work/out/hook-input.json"
fi
