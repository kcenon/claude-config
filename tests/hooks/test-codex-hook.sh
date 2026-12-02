#!/bin/bash
# test-codex-hook.sh
# The Codex PreToolUse entry adapters/codex/hooks/pre-tool-use.sh (#1078): a
# Codex hook input on stdin, the core guards run on tool_input.command, and
# the answer in the contract Codex honours: exit 0 with no output to allow,
# exit 2 with a non-empty reason on stderr to block, and an ask of a core
# guard sent as a block whose reason says the user has to run the command.
#
# Each case names the defect it catches. The guard rules are pinned by the
# hook suites and the core CLI by test-core-guards.sh; this suite pins only
# what the Codex entry adds.
#
# Run: bash tests/hooks/test-codex-hook.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ENTRY="$REPO_ROOT/adapters/codex/hooks/pre-tool-use.sh"
CORE="$REPO_ROOT/core/guards"
ASK_NOTE="the user has to run it in their own terminal"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/codex-hook.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# payload <command> [<cwd>] [<tool name>]: a Codex PreToolUse input.
payload() {
    jq -nc --arg c "$1" --arg d "${2:-$REPO_ROOT}" --arg t "${3:-Bash}" \
        '{hook_event_name: "PreToolUse", tool_name: $t, tool_input: {command: $c}, cwd: $d}'
}

# run_raw <entry> <stdin text>: sets RC, OUT, ERR.
run_raw() {
    RC=0
    printf '%s' "$2" | bash "$1" > "$TMP/out" 2> "$TMP/err" || RC=$?
    OUT="$(cat "$TMP/out")"
    ERR="$(cat "$TMP/err")"
}

# expect <label> <rc> <stderr substring or ""> : stderr must be empty for "".
# stdout must always be empty: the entry writes no JSON and no notes.
expect() {
    local label="$1" want_rc="$2" want_err="$3"
    if [ "$RC" != "$want_rc" ]; then
        fail "$label: exit $RC, expected $want_rc (stderr: ${ERR:-<empty>})"
    elif [ -n "$OUT" ]; then
        fail "$label: stdout should be empty, got: $OUT"
    elif [ -z "$want_err" ] && [ -n "$ERR" ]; then
        fail "$label: stderr should be empty, got: $ERR"
    elif [ -n "$want_err" ] && [ -z "$ERR" ]; then
        fail "$label: exit $RC with an empty reason on stderr"
    elif [ -n "$want_err" ] && [[ "$ERR" != *"$want_err"* ]]; then
        fail "$label: stderr lacks '$want_err': $ERR"
    else
        pass "$label"
    fi
}

echo "=== Codex PreToolUse entry (pre-tool-use.sh) ==="

# Defect: an allow is answered with output or a non-zero exit.
run_raw "$ENTRY" "$(payload 'ls -la')"
expect "allow: ls exits 0 with no output" 0 ""

# Defect: a block loses its reason (exit 2 with empty stderr does not block on
# Codex), exits with another code, or is written as JSON on stdout.
run_raw "$ENTRY" "$(payload 'git push origin main')"
expect "block: push to main exits 2 with the guard's reason" 2 "Direct push to protected branch 'main'"

# Defect: an ask leaks through as an allow (0) or as exit 3, which Codex
# treats as a failed hook and runs the command; or the note is missing.
run_raw "$ENTRY" "$(payload 'git clean -fd')"
expect "ask: git clean -f exits 2" 2 "$ASK_NOTE"
core_err="$(bash "$CORE/dangerous-command-guard.sh" 'git clean -fd' "$REPO_ROOT" 2>&1 > /dev/null)"
if [ -n "$core_err" ] && [ "$(printf '%s\n' "$ERR" | head -n 1)" = "$core_err" ]; then
    pass "ask: the reason is the core guard's reason, unchanged, before the note"
else
    fail "ask: expected the core reason '$core_err' first, got: $ERR"
fi

# Defect: the cwd of the hook input is ignored. The same relative path leaves
# the work tree from the top level but stays inside it from a subdirectory.
mkdir -p "$TMP/repo/sub"
git -C "$TMP/repo" init -q
run_raw "$ENTRY" "$(payload 'rm -rf ../x' "$TMP/repo")"
expect "cwd: rm -rf ../x from the top level is blocked as an ask" 2 "$ASK_NOTE"
run_raw "$ENTRY" "$(payload 'rm -rf ../x' "$TMP/repo/sub")"
expect "cwd: rm -rf ../x from a subdirectory is allowed" 0 ""

# Defect: a note that comes with an allow (here the coarse-scan note of a
# command over the tokenizer budget) reaches stdout or stderr.
long="echo $(printf 'a%.0s' $(seq 1 17000))"
run_raw "$ENTRY" "$(payload "$long")"
expect "allow with a note: the note is dropped, exit 0 with no output" 0 ""

# Defect: a tool call that is not Bash is guarded (apply_patch carries patch
# text, not a command) or blocked.
run_raw "$ENTRY" "$(payload 'rm -rf /' "$REPO_ROOT" apply_patch)"
expect "not Bash: apply_patch is allowed" 0 ""

# Defect: merge-gate-guard is not reached from the Codex entry.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" << 'STUB'
#!/bin/sh
echo '[{"bucket":"fail","name":"build","state":"FAILURE"}]'
STUB
chmod +x "$TMP/bin/gh"
RC=0
payload 'gh pr merge 42 --squash' | PATH="$TMP/bin:$PATH" bash "$ENTRY" > "$TMP/out" 2> "$TMP/err" || RC=$?
OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
expect "merge gate: a failing check blocks the merge" 2 "Merge blocked by ABSOLUTE CI GATE"

echo ""
echo "=== fail-closed paths ==="

# Defect: input that cannot be read lets the command through.
run_raw "$ENTRY" 'not json'
expect "unreadable input: exits 2 with a reason" 2 "not a JSON object"
run_raw "$ENTRY" ''
expect "empty input: exits 2 with a reason" 2 "no hook input"
run_raw "$ENTRY" '{"tool_name":"Bash","tool_input":{}}'
expect "Bash without a command: exits 2 with a reason" 2 "without a tool_input.command"

# Defect: without jq the entry cannot read the input and lets it through.
mkdir -p "$TMP/nojq"
for tool in bash cat; do ln -s "$(command -v "$tool")" "$TMP/nojq/$tool"; done
RC=0
payload 'ls' > "$TMP/in"
PATH="$TMP/nojq" "$TMP/nojq/bash" "$ENTRY" < "$TMP/in" > "$TMP/out" 2> "$TMP/err" || RC=$?
OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
expect "jq missing: exits 2 with a reason" 2 "jq not found"

# Defect: an entry without its core guards fails open.
mkdir -p "$TMP/bare"
cp "$ENTRY" "$TMP/bare/"
run_raw "$TMP/bare/pre-tool-use.sh" "$(payload 'ls')"
expect "core guard missing: exits 2 with a reason" 2 "core guard missing"

# Defect: a guard that ends without a verdict (an unknown exit code) is taken
# as an allow, or a guard's block with empty stderr is passed on with empty
# stderr, which Codex does not block on.
mkdir -p "$TMP/stub/guards"
cp "$ENTRY" "$TMP/stub/"
printf '#!/bin/bash\nexit 5\n' > "$TMP/stub/guards/dangerous-command-guard.sh"
run_raw "$TMP/stub/pre-tool-use.sh" "$(payload 'ls')"
expect "guard without a verdict: exits 2 with a reason" 2 "no verdict"
printf '#!/bin/bash\nexit 2\n' > "$TMP/stub/guards/dangerous-command-guard.sh"
run_raw "$TMP/stub/pre-tool-use.sh" "$(payload 'ls')"
expect "guard block with empty stderr: exits 2 with a reason" 2 "blocked without a reason"

# Defect: the installed layout (hooks/, hooks/guards/, hooks/lib/) cannot find
# the core guards or their libraries.
mkdir -p "$TMP/inst/hooks/guards" "$TMP/inst/hooks/lib"
cp "$ENTRY" "$TMP/inst/hooks/"
cp "$CORE"/*.sh "$TMP/inst/hooks/guards/"
cp "$CORE"/lib/*.sh "$TMP/inst/hooks/lib/"
run_raw "$TMP/inst/hooks/pre-tool-use.sh" "$(payload 'git clean -fd')"
expect "installed layout: the entry finds guards/ and lib/ and blocks the ask" 2 "git clean -f permanently deletes untracked files"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
