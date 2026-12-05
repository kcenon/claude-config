#!/bin/bash
# test-core-guards.sh
# The CLI contract of the bash core guards in core/guards/ (#1077): a command
# string in, no hook payload; exit 0 allow, exit 2 block, exit 3 ask; a block
# or an ask carries a non-empty reason on stderr.
#
# Each case names the defect it catches. The rules themselves are pinned by
# the hook suites (test-dangerous-command-guard.sh, the golden table, the
# merge-gate suites); this suite pins only what the CLI adds around them.
#
# Run: bash tests/hooks/test-core-guards.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CORE="$REPO_ROOT/core/guards"
ADAPTER="$REPO_ROOT/adapters/claude/hooks"
DCG="$CORE/dangerous-command-guard.sh"
MGG="$CORE/merge-gate-guard.sh"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-guards.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# run_cli <script> <args...>: sets RC, OUT (stdout), ERR (stderr).
run_cli() {
    local script="$1"
    shift
    RC=0
    bash "$script" "$@" > "$TMP/out" 2> "$TMP/err" || RC=$?
    OUT="$(cat "$TMP/out")"
    ERR="$(cat "$TMP/err")"
}

# expect <label> <rc> <stderr-substring or ""> : stderr must be empty when ""
expect() {
    local label="$1" want_rc="$2" want_err="$3"
    if [ "$RC" != "$want_rc" ]; then
        fail "$label: exit $RC, expected $want_rc (stderr: ${ERR:-<empty>})"
        return
    fi
    if [ -z "$want_err" ]; then
        if [ -n "$ERR" ]; then
            fail "$label: stderr should be empty, got: $ERR"
            return
        fi
    elif [ -z "$ERR" ]; then
        fail "$label: exit $RC with an empty reason on stderr"
        return
    elif [[ "$ERR" != *"$want_err"* ]]; then
        fail "$label: stderr lacks '$want_err': $ERR"
        return
    fi
    pass "$label"
}

# hook_reason <adapter> <command> <cwd>: the permissionDecisionReason the Claude
# entry gives for the same command.
hook_reason() {
    jq -nc --arg c "$2" --arg d "$3" '{tool_input: {command: $c}, cwd: $d}' \
        | CLAUDE_LOG_DIR="$TMP/logs" bash "$1" 2> /dev/null \
        | jq -r '.hookSpecificOutput.permissionDecisionReason // empty'
}

echo "=== dangerous-command-guard (core CLI) ==="

# Defect: the CLI treats a harmless command as a verdict (non-zero exit) or
# prints noise.
run_cli "$DCG" 'ls -la' "$REPO_ROOT"
expect "allow: ls exits 0, stderr empty" 0 ""
[ -z "$OUT" ] && pass "allow: ls prints nothing on stdout" || fail "allow: ls printed on stdout: $OUT"

# Defect: a deny loses its reason (exit 2 with empty stderr does not block on
# Codex) or is collapsed into an ask.
run_cli "$DCG" 'git push origin main' "$REPO_ROOT"
expect "block: push to main exits 2 with the reason" 2 "Direct push to protected branch 'main'"

# Defect: an ask is collapsed into a block (2) or an allow (0).
run_cli "$DCG" 'git clean -fd' "$REPO_ROOT"
expect "ask: git clean -f exits 3 with the reason" 3 "git clean -f permanently deletes untracked files"

# Defect: the CLI and the Claude entry disagree; the reason the CLI prints must
# be the very reason the hook sends.
cli_reason="$ERR"
hook="$(hook_reason "$ADAPTER/dangerous-command-guard.sh" 'git clean -fd' "$REPO_ROOT")"
if [ -n "$hook" ] && [ "$hook" = "$cli_reason" ]; then
    pass "ask: CLI reason equals the Claude entry's permissionDecisionReason"
else
    fail "ask: CLI reason '$cli_reason' differs from hook reason '$hook'"
fi

# Defect: the <cwd> argument is ignored. The same relative path leaves the
# work tree from the top level but stays inside it from a subdirectory.
mkdir -p "$TMP/repo/sub"
git -C "$TMP/repo" init -q
run_cli "$DCG" 'rm -rf ../x' "$TMP/repo"
expect "cwd: rm -rf ../x from the top level asks" 3 "reaches the repository top level or outside the work tree"
run_cli "$DCG" 'rm -rf ../x' "$TMP/repo/sub"
expect "cwd: rm -rf ../x from a subdirectory is allowed" 0 ""

# Defect: no command fails open.
run_cli "$DCG"
expect "no argument: exits 2 with a usage reason" 2 "usage: dangerous-command-guard.sh"

# Defect: an empty command string fails open or blocks silently. The rules
# allow an empty command; the point is a clean exit 0.
run_cli "$DCG" '' "$REPO_ROOT"
expect "empty command: exits 0, stderr empty" 0 ""

# Defect: sourcing the file as a library runs the CLI (it would exit the
# Claude entry before it reads the payload) or prints.
lib_out="$(bash -c '. "$1" && type dcg_check > /dev/null && echo sourced' _ "$DCG" 2>&1)"
[ "$lib_out" = "sourced" ] && pass "library: sourcing defines dcg_check and runs nothing" \
    || fail "library: sourcing printed or exited: $lib_out"

# Defect: the installed layout cannot find tokenize-shell.sh. The installers
# put the core guard in ~/.claude/hooks/guards/ and keep the library in
# ~/.claude/hooks/lib/; without it the guard cannot tokenize and the verdict
# changes.
mkdir -p "$TMP/inst/hooks/guards" "$TMP/inst/hooks/lib"
cp "$DCG" "$MGG" "$TMP/inst/hooks/guards/"
cp "$CORE/lib/tokenize-shell.sh" "$CORE/lib/timeout-wrapper.sh" "$TMP/inst/hooks/lib/"
run_cli "$TMP/inst/hooks/guards/dangerous-command-guard.sh" 'git clean -fd' "$REPO_ROOT"
expect "installed layout: core guard sources hooks/lib/ and asks" 3 "git clean -f permanently deletes untracked files"

# Defect: the installed Claude entry cannot find its core guard in
# hooks/guards/, or the core guard cannot find hooks/lib/.
cp "$ADAPTER/dangerous-command-guard.sh" "$ADAPTER/merge-gate-guard.sh" "$TMP/inst/hooks/"
hook="$(hook_reason "$TMP/inst/hooks/dangerous-command-guard.sh" 'git clean -fd' "$REPO_ROOT")"
[[ "$hook" == "git clean -f permanently deletes untracked files"* ]] \
    && pass "installed layout: the entry sources hooks/guards/ and asks" \
    || fail "installed layout: expected the git clean ask, got '$hook'"

# Defect: an entry without its core guard fails open (dangerous-command-guard
# must deny; merge-gate-guard allows by policy but must say the gate did not run).
mkdir -p "$TMP/bare"
cp "$ADAPTER/dangerous-command-guard.sh" "$ADAPTER/merge-gate-guard.sh" "$TMP/bare/"
hook="$(hook_reason "$TMP/bare/dangerous-command-guard.sh" 'ls' "$REPO_ROOT")"
[[ "$hook" == *"core guard missing"* ]] \
    && pass "core guard missing: dangerous-command-guard entry denies with a reason" \
    || fail "core guard missing: expected a deny naming the core guard, got '$hook'"
mgg_json="$(jq -nc '{tool_input: {command: "gh pr merge 42"}}' | bash "$TMP/bare/merge-gate-guard.sh" 2> /dev/null)"
if [ "$(jq -r '.hookSpecificOutput.permissionDecision' <<< "$mgg_json")" = "allow" ] \
    && [[ "$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$mgg_json")" == *"core guard missing"* ]]; then
    pass "core guard missing: merge-gate-guard entry allows and says the gate did not run"
else
    fail "core guard missing: merge-gate-guard entry answered $mgg_json"
fi

# Defect: without the tokenizer the CLI fails open. The source of the library
# does not stop the script, so the CLI must check for it.
mkdir -p "$TMP/nolib/guards"
cp "$DCG" "$TMP/nolib/guards/"
run_cli "$TMP/nolib/guards/dangerous-command-guard.sh" 'git clean -fd' "$REPO_ROOT"
expect "missing tokenizer: exits 2 with a reason" 2 "tokenize-shell.sh not found"

echo ""
echo "=== merge-gate-guard (core CLI) ==="

# Stub gh: the core guard calls `gh pr checks <n> --json ...`.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" << 'STUB'
#!/bin/bash
case "${MOCK_MODE:-}" in
    pass) echo '[{"bucket":"pass","name":"build","state":"COMPLETED"}]' ;;
    fail) echo '[{"bucket":"fail","name":"build","state":"FAILURE"}]' ;;
    *) echo "stub gh: no MOCK_MODE" >&2; exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh"

# Defect: a merge with a failing check is let through, or blocked without a
# reason.
RC=0
PATH="$TMP/bin:$PATH" MOCK_MODE=fail bash "$MGG" 'gh pr merge 42 --squash' > "$TMP/out" 2> "$TMP/err" || RC=$?
OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
expect "block: failing check exits 2 with the reason" 2 "Merge blocked by ABSOLUTE CI GATE"

# Defect: a merge with every check passing is blocked.
RC=0
PATH="$TMP/bin:$PATH" MOCK_MODE=pass bash "$MGG" 'gh pr merge 42 --squash' > "$TMP/out" 2> "$TMP/err" || RC=$?
OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
expect "allow: passing checks exit 0" 0 ""

# Defect: a command outside the gate's scope reaches gh or is blocked.
run_cli "$MGG" 'git status'
expect "allow: non-merge command exits 0" 0 ""

# Defect: no command fails open.
run_cli "$MGG"
expect "no argument: exits 2 with a usage reason" 2 "usage: merge-gate-guard.sh"

# Defect: the installed layout cannot find timeout-wrapper.sh; sourcing would
# fail and the CLI would turn that into a block without the gate running.
RC=0
PATH="$TMP/bin:$PATH" MOCK_MODE=pass bash "$TMP/inst/hooks/guards/merge-gate-guard.sh" 'gh pr merge 42' \
    > "$TMP/out" 2> "$TMP/err" || RC=$?
OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
expect "installed layout: core guard sources hooks/lib/ and allows" 0 ""

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
