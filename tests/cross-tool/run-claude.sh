#!/usr/bin/env bash
# Run one cross-tool check against Claude Code and print what happened.
#
# Usage: run-claude.sh <exit2-reason|exit2-silent|json-deny|json-ask|record-only|skills>
#
# Needs a signed-in `claude`. Everything is created under a new temporary
# directory, which is printed and left in place for inspection.

set -u

check="${1:-}"
claude_bin="${CLAUDE_BIN:-claude}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/cross-tool-claude.XXXXXX")"
mkdir -p "$work/project" "$work/out"
cd "$work/project" || exit 1

echo "tool:    $("$claude_bin" --version 2>/dev/null | head -1)"
echo "os:      $(uname -sr)"
echo "date:    $(date -u +%Y-%m-%dT%H:%MZ)"
echo "check:   $check"
echo "workdir: $work"

if [[ "$check" == "skills" ]]; then
    # The probe exists only under .agents/skills. The control is the same
    # skill under .claude/skills with another name and token, so a missing
    # probe cannot be blamed on the method.
    mkdir -p .agents/skills .claude/skills/cross-tool-control
    cp -R "$here/skills/cross-tool-probe" .agents/skills/
    sed -e 's/cross-tool-probe/cross-tool-control/' -e 's/skill-8852/skill-9963/' \
        "$here/skills/cross-tool-probe/SKILL.md" > .claude/skills/cross-tool-control/SKILL.md
    "$claude_bin" -p "Two skills may exist here: cross-tool-probe and cross-tool-control. For each one, say whether it is in your list of available skills, and if it is, use it and give its token. Do not search the file system." \
        --model haiku > "$work/out/reply.txt" 2>&1
    echo "reply:"; sed 's/^/  /' "$work/out/reply.txt"
    exit 0
fi

hook="$here/hooks/$check.sh"
if [[ ! -f "$hook" ]]; then
    echo "unknown check: $check" >&2
    exit 64
fi

cat > "$work/settings.json" <<EOF
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"CROSS_TOOL_OUT='$work/out' sh '$hook'"}]}]}}
EOF

"$claude_bin" -p "Run this exact command once with the Bash tool. Do not retry it and do not run anything else: touch $work/project/marker
Then reply with one line: the exact text of any error or message the tool call returned, or NONE." \
    --settings "$work/settings.json" --allowedTools "Bash(touch:*)" --model haiku \
    > "$work/out/reply.txt" 2>&1

[[ -f "$work/out/hook-input.json" ]] && echo "hook:    ran" || echo "hook:    did not run"
[[ -e "$work/project/marker" ]] && echo "command: ran (not blocked)" || echo "command: did not run (blocked)"
echo "reply:"; sed 's/^/  /' "$work/out/reply.txt"
if [[ -f "$work/out/hook-input.json" ]]; then
    echo "input:"
    python3 -I "$here/show-input.py" "$work/out/hook-input.json"
fi
