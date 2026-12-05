#!/bin/bash
# Test suite for the opt-in guard ask mode (#1094): the remedy the core
# dangerous-command-guard gives to an ask, what the Claude Code entries answer
# with CLAUDE_GUARD_ASK_MODE=resolve, with and without auto mode and the
# installer's auto mode profile marker, and the remedy line of the Codex entry.
# Run: bash tests/hooks/test-guard-ask-mode.sh
#
# Each case names the defect it catches. The PowerShell twin is
# tests/hooks/test-guard-ask-mode.ps1.

set -uo pipefail

cd "$(dirname "$0")/../.." || exit 1
REPO_ROOT="$PWD"
CORE="$REPO_ROOT/core/guards/dangerous-command-guard.sh"
DCG="$REPO_ROOT/adapters/claude/hooks/dangerous-command-guard.sh"
MGG="$REPO_ROOT/adapters/claude/hooks/merge-gate-guard.sh"
BGD="$REPO_ROOT/adapters/claude/hooks/bash-guard-dispatcher.sh"
CODEX="$REPO_ROOT/adapters/codex/hooks/pre-tool-use.sh"
CORPUS="$REPO_ROOT/tests/hooks/fixtures/dcg-corpus"

PASS=0
FAIL=0
ERRORS=()
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); ERRORS+=("FAIL: $1"); echo "  FAIL: $1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/guard-ask-mode.XXXXXX")" || { echo "mktemp failed"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_LOG_DIR="$TMP/logs"
unset CLAUDE_GUARD_ASK_MODE
# The marker of the installer's auto mode profile. The cases run with it unless
# they say otherwise; it has no effect without CLAUDE_GUARD_ASK_MODE=resolve.
export CLAUDE_GUARD_AUTO_PROFILE=1

# mk_repo <dir>: a repository with one commit on main and a branch feat.
mk_repo() {
    rm -rf "$1"
    git init -q -b main "$1"
    git -C "$1" config user.email t@example.com
    git -C "$1" config user.name t
    echo a > "$1/f"
    git -C "$1" add f
    git -C "$1" commit -qm one
    git -C "$1" checkout -q -b feat
}

# entry <hook> <ask mode, "" = unset> <permission_mode> <command> <cwd>: the
# hook's stdout for one Bash payload.
entry() {
    local hook="$1" mode="$2" pm="$3" cmd="$4" cwd="$5"
    jq -nc --arg c "$cmd" --arg d "$cwd" --arg pm "$pm" \
        '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, permission_mode: $pm}' \
        | if [ -n "$mode" ]; then CLAUDE_GUARD_ASK_MODE="$mode" bash "$hook"; else bash "$hook"; fi 2> /dev/null
}

decision() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2> /dev/null || echo "unparseable"; }
reason() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2> /dev/null; }

# cli <command> <cwd>: CLI_RC, CLI_ERR (reason) and CLI_OUT (remedy) of the core.
cli() {
    CLI_RC=0
    CLI_ERR="$(bash "$CORE" "$1" "$2" 2>&1 > "$TMP/cli-out")" || CLI_RC=$?
    CLI_OUT="$(cat "$TMP/cli-out")"
}

REPO="$TMP/repo"
mk_repo "$REPO"
echo changed > "$REPO/f"

# --- Asks with a remedy ------------------------------------------------------
echo "=== asks with a remedy: refused in resolve mode, with the steps ==="

# expect_remedied <label> <command> <cwd>
#   Defects: the core loses the remedy of this rule (the reason text no longer
#   matches its row of dcg_remedy); resolve mode leaves it an ask, or turns it
#   into an allow; the deny reason drops the original concern or the remedy;
#   the mode leaks into the default (unset) answer.
expect_remedied() {
    local label="$1" cmd="$2" cwd="$3" out pm
    cli "$cmd" "$cwd"
    if [ "$CLI_RC" != 3 ] || [ -z "$CLI_ERR" ] || [ -z "$CLI_OUT" ]; then
        fail "$label: core CLI should ask with a reason and a remedy (exit $CLI_RC, reason '$CLI_ERR', remedy '$CLI_OUT')"
        return
    fi
    out="$(entry "$DCG" "" default "$cmd" "$cwd")"
    if [ "$(decision "$out")" != ask ] || [ "$(reason "$out")" != "$CLI_ERR" ]; then
        fail "$label: unset mode should ask with the CLI reason unchanged, got: $out"
        return
    fi
    for pm in default auto; do
        out="$(entry "$DCG" resolve "$pm" "$cmd" "$cwd")"
        local r
        r="$(reason "$out")"
        if [ "$(decision "$out")" != deny ]; then
            fail "$label: resolve mode ($pm) should deny, got: ${out:-<no output>}"
            return
        fi
        case "$r" in
            "$CLI_ERR"$'\n'"Resolve mode (CLAUDE_GUARD_ASK_MODE=resolve): "*"Do not ask them; remove the concern yourself, then run the command again. $CLI_OUT") ;;
            *) fail "$label: resolve mode ($pm) reason lacks the concern, the instruction or the remedy: $r"; return ;;
        esac
    done
    pass "$label"
}

expect_remedied "dirty tree: git reset --hard" 'git reset --hard' "$REPO"
expect_remedied "dirty tree: git checkout -- <path>" 'git checkout -- f' "$REPO"
expect_remedied "dirty tree: git checkout ." 'git checkout .' "$REPO"
expect_remedied "dirty tree: git checkout -f" 'git checkout -f main' "$REPO"
expect_remedied "dirty tree: git switch --discard-changes" 'git switch --discard-changes main' "$REPO"
expect_remedied "dirty tree: git restore" 'git restore f' "$REPO"
expect_remedied "work tree not known statically" 'cd "$D" && git reset --hard' "$REPO"
expect_remedied "git clean -f" 'git clean -fd' "$REPO"
expect_remedied "git push --force" 'git push --force origin feat' "$REPO"
expect_remedied "find -delete" 'find . -name "*.tmp" -delete' "$REPO"
expect_remedied "rm through xargs" 'ls | xargs rm' "$REPO"
expect_remedied "unresolved command name" '$X -c "git clean -f"' "$REPO"
expect_remedied "download into an unresolved command name" 'curl -s https://example.com/x | $X' "$REPO"
expect_remedied "stdin text that cannot be inspected" 'echo "$C" | bash' "$REPO"
expect_remedied "ask inside a bash -c payload" "bash -c 'git clean -f; git reset --hard'" "$REPO"
DCG_TOKENIZER_MAX_BYTES=64 expect_remedied "input over the tokenizer budget" \
    "git status; echo 'padding padding padding padding padding'; git reset --hard" "$REPO"

# --- Asks without a remedy ---------------------------------------------------
echo ""
echo "=== asks without a remedy: never an allow ==="

# expect_unremedied <label> <command> <cwd>
#   Defects: a remedy is attached where no step makes the command allowed (a
#   dead end that blocks the user's own intent); resolve mode turns the ask
#   into an allow; under auto mode with the profile it answers ask or allow,
#   which keeps the call from the classifier, instead of no decision; under
#   auto mode without the profile it gives no decision, which lets an allow
#   rule such as Bash(git stash:*) run the command unreviewed.
expect_unremedied() {
    local label="$1" cmd="$2" cwd="$3" out base
    cli "$cmd" "$cwd"
    if [ "$CLI_RC" != 3 ] || [ -n "$CLI_OUT" ]; then
        fail "$label: core CLI should ask without a remedy (exit $CLI_RC, remedy '$CLI_OUT')"
        return
    fi
    base="$(entry "$DCG" "" default "$cmd" "$cwd")"
    out="$(entry "$DCG" resolve default "$cmd" "$cwd")"
    if [ "$(decision "$out")" != ask ] || [ "$out" != "$base" ]; then
        fail "$label: resolve mode without auto mode should give the same ask as unset, got: $out"
        return
    fi
    out="$(entry "$DCG" resolve auto "$cmd" "$cwd")"
    if [ -n "$out" ]; then
        fail "$label: resolve mode under auto mode should give no decision, got: $out"
        return
    fi
    base="$(entry "$DCG" "" auto "$cmd" "$cwd")"
    out="$(CLAUDE_GUARD_AUTO_PROFILE='' entry "$DCG" resolve auto "$cmd" "$cwd")"
    if [ "$(decision "$out")" != ask ] || [ "$out" != "$base" ]; then
        fail "$label: under auto mode without the profile marker resolve mode should give the same ask as unset, got: $out"
        return
    fi
    pass "$label"
}

expect_unremedied "git stash drop" 'git stash drop' "$REPO"
expect_unremedied "git stash clear inside a payload" "bash -c 'git stash clear'" "$REPO"
expect_unremedied "git push --delete" 'git push --delete origin feat' "$REPO"
expect_unremedied "git push --force --delete (one reason, force part remediable)" 'git push --force --delete origin feat' "$REPO"
expect_unremedied "rm -rf ." 'rm -rf .' "$REPO"
expect_unremedied "rm -rf of a path outside the repository" 'rm -rf ../x' "$REPO"
expect_unremedied "rm -rf of an absolute path outside the temp roots" 'rm -rf /opt/guard-ask-mode-x' "$REPO"
expect_unremedied "gh release delete" 'gh release delete v1' "$REPO"
expect_unremedied "gh api -X DELETE" 'gh api -X DELETE repos/o/r/issues/1' "$REPO"
expect_unremedied "an ask with a remedy and one without, chained" 'git reset --hard && git stash drop' "$REPO"
expect_unremedied "the same, inside one payload" "bash -c 'git clean -f; git stash clear'" "$REPO"

# Defect: an allow survives under auto mode and keeps every call from the
# classifier (Claude Code skips the auto mode classifier on a hook allow).
out="$(entry "$DCG" resolve auto 'ls -la' "$REPO")"
[ -z "$out" ] && pass "allow under auto mode: no decision" || fail "allow under auto mode should give no decision, got: $out"
out="$(entry "$DCG" resolve default 'ls -la' "$REPO")"
[ "$(decision "$out")" = allow ] && pass "allow in resolve mode without auto mode: still allow" \
    || fail "allow in resolve mode without auto mode should stay allow, got: $out"
# Defect: the marker check is missing, so a session put in auto mode without
# the profile loses the guard's allow (harmless alone, but the same check
# guards the deferred asks above).
out="$(CLAUDE_GUARD_AUTO_PROFILE='' entry "$DCG" resolve auto 'ls -la' "$REPO")"
[ "$(decision "$out")" = allow ] && pass "allow under auto mode without the profile marker: still allow" \
    || fail "allow under auto mode without the profile marker should stay allow, got: $out"

# Defect: the coarse-scan note is lost, or still carries an allow, under auto mode.
out="$(DCG_TOKENIZER_MAX_BYTES=64 entry "$DCG" resolve auto "echo 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'" "$REPO")"
if [ "$(decision "$out")" = none ] && printf '%s' "$out" | jq -e '.hookSpecificOutput.additionalContext | test("Coarse-scan")' > /dev/null 2>&1; then
    pass "coarse-scan allow under auto mode: the note without a decision"
else
    fail "coarse-scan allow under auto mode should keep the note and drop the decision, got: $out"
fi

# Defect: a value other than "resolve" switches the mode on.
for v in ask RESOLVE auto; do
    out="$(entry "$DCG" "$v" auto 'git reset --hard' "$REPO")"
    base="$(entry "$DCG" "" auto 'git reset --hard' "$REPO")"
    if [ "$out" = "$base" ] && [ "$(decision "$out")" = ask ]; then
        pass "CLAUDE_GUARD_ASK_MODE=$v behaves as unset"
    else
        fail "CLAUDE_GUARD_ASK_MODE=$v should behave as unset, got: $out"
    fi
done

# --- The whole path: refused, resolved, allowed --------------------------------
echo ""
echo "=== following the remedy leads to an allowed command ==="

# Defect: the remedy of the dirty-tree rules leaves the tree dirty (a stash
# without untracked files), so the same command is refused again: a dead end.
mk_repo "$TMP/path"
echo changed > "$TMP/path/f"
echo new > "$TMP/path/untracked.txt"
out="$(entry "$DCG" resolve default 'git reset --hard' "$TMP/path")"
if [ "$(decision "$out")" = deny ]; then
    git -C "$TMP/path" stash push --include-untracked -q
    out="$(entry "$DCG" resolve default 'git reset --hard' "$TMP/path")"
    if [ "$(decision "$out")" = allow ] && git -C "$TMP/path" stash list | grep -q .; then
        pass "dirty tree: refused, then allowed after git stash push --include-untracked, with the changes kept"
    else
        fail "dirty tree: after the remedy the command should be allowed and the stash kept, got: $out"
    fi
else
    fail "dirty tree: resolve mode should refuse first, got: $out"
fi

# expect_allowed <label> <command> <cwd>: the command a remedy names is allowed.
# Defect: a remedy points at a command the guard itself refuses or asks about.
expect_allowed() {
    local out
    out="$(entry "$DCG" resolve default "$2" "$3")"
    [ "$(decision "$out")" = allow ] && pass "$1" || fail "$1: expected allow, got: $out"
}
mk_repo "$TMP/clean"
expect_allowed "the stash the remedies name is allowed" 'git stash push --include-untracked' "$REPO"
expect_allowed "git clean -n (the preview) is allowed" 'git clean -n -d' "$REPO"
expect_allowed "removing named paths with rm is allowed" 'rm a.tmp b.tmp' "$REPO"
expect_allowed "--force-with-lease is allowed" 'git push --force-with-lease origin feat' "$REPO"
expect_allowed "find without -delete is allowed" 'find . -name "*.tmp"' "$REPO"
expect_allowed "the producer alone is allowed" 'ls' "$REPO"
expect_allowed "a literal work tree path on a clean tree is allowed" "git -C $TMP/clean reset --hard" "$REPO"
expect_allowed "a literal shell payload is allowed" "bash -c 'git status'" "$REPO"

# --- Deny verdicts do not change -----------------------------------------------
echo ""
echo "=== every deny of the corpus is the same deny in each mode ==="

# Defect: the mode changes a block, its reason, or turns it into no decision.
seen=0
for f in "$CORPUS"/deny/*.json; do
    [ -f "$f" ] || continue
    cmd="$(jq -r '.tool_input.command // empty' "$f" 2> /dev/null)"
    [ -n "$cmd" ] || continue
    seen=$((seen + 1))
    base="$(entry "$DCG" "" default "$cmd" "$REPO")"
    for combo in "resolve default" "resolve auto"; do
        set -- $combo
        out="$(entry "$DCG" "$1" "$2" "$cmd" "$REPO")"
        if [ "$(decision "$base")" != deny ] || [ "$out" != "$base" ]; then
            fail "deny/$(basename "$f" .json) ($combo): expected the unset deny '$base', got '$out'"
            continue 2
        fi
    done
done
[ "$seen" -ge 30 ] && pass "deny corpus: $seen cases, identical in all modes" \
    || fail "deny corpus: expected at least 30 cases, found $seen"

# --- merge-gate-guard ------------------------------------------------------------
echo ""
echo "=== merge-gate-guard ==="

# A gh that reports one failing check, so the gate denies.
mkdir -p "$TMP/bin"
printf '#!/bin/sh\necho %s\n' "'[{\"bucket\":\"fail\",\"name\":\"Build\",\"state\":\"FAILURE\"}]'" > "$TMP/bin/gh"
chmod +x "$TMP/bin/gh"

# Defect: the gate's allow survives under auto mode and keeps the merge from
# the classifier; or its deny is lost in the mode.
out="$(entry "$MGG" resolve auto 'git status' "$REPO")"
[ -z "$out" ] && pass "merge-gate: allow under auto mode gives no decision" || fail "merge-gate: expected no decision, got: $out"
out="$(entry "$MGG" resolve default 'git status' "$REPO")"
[ "$(decision "$out")" = allow ] && pass "merge-gate: allow without auto mode stays allow" || fail "merge-gate: expected allow, got: $out"
out="$(PATH="$TMP/bin:$PATH" entry "$MGG" resolve auto 'gh pr merge 7 --squash' "$REPO")"
[ "$(decision "$out")" = deny ] && pass "merge-gate: a failing check still denies under auto mode" \
    || fail "merge-gate: a failing check should deny, got: $out"

# --- Windows dispatcher, first stage -----------------------------------------
echo ""
echo "=== bash-guard-dispatcher.sh (first stage) ==="

# A pwsh that must not run: the fast path answers without it.
printf '#!/bin/sh\necho "pwsh ran" >&2\nexit 9\n' > "$TMP/bin/pwsh"
chmod +x "$TMP/bin/pwsh"
fast() {
    local mode="$1" pm="$2"
    jq -nc --arg pm "$pm" '{tool_name: "Bash", tool_input: {command: "ls -la", description: "list"}, permission_mode: $pm}' \
        | if [ -n "$mode" ]; then CLAUDE_GUARD_ASK_MODE="$mode" PATH="$TMP/bin:$PATH" bash "$BGD"; else PATH="$TMP/bin:$PATH" bash "$BGD"; fi 2>&1
}
# Defect: the fast path's own allow keeps every unguarded call from the
# classifier under auto mode, or the mode changes the default fast path.
out="$(fast resolve auto)"
[ -z "$out" ] && pass "first stage: no decision in resolve mode under auto mode" || fail "first stage: expected no output, got: $out"
out="$(fast "" auto)"
[ "$(decision "$out")" = allow ] && pass "first stage: unset mode keeps the allow" || fail "first stage: expected allow, got: $out"
out="$(fast resolve default)"
[ "$(decision "$out")" = allow ] && pass "first stage: resolve mode without auto mode keeps the allow" || fail "first stage: expected allow, got: $out"
out="$(CLAUDE_GUARD_AUTO_PROFILE='' fast resolve auto)"
[ "$(decision "$out")" = allow ] && pass "first stage: auto mode without the profile marker keeps the allow" || fail "first stage: expected allow, got: $out"

# --- Codex entry -----------------------------------------------------------------
echo ""
echo "=== Codex entry (pre-tool-use.sh) ==="

codex() {
    CX_RC=0
    CX_ERR="$(jq -nc --arg c "$1" --arg d "$2" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' \
        | bash "$CODEX" 2>&1 > /dev/null)" || CX_RC=$?
}
# Defect: the remedy of an ask does not reach Codex, which can only block, or
# it displaces the reason from the first line.
cli 'git clean -fd' "$REPO"
codex 'git clean -fd' "$REPO"
if [ "$CX_RC" = 2 ] && [ "$(printf '%s\n' "$CX_ERR" | head -n 1)" = "$CLI_ERR" ] \
    && printf '%s' "$CX_ERR" | grep -qF "To go on without the user, remove the concern and run the command again: $CLI_OUT"; then
    pass "Codex: an ask with a remedy blocks with the reason first and the remedy"
else
    fail "Codex: expected exit 2, the reason first and the remedy line, got exit $CX_RC: $CX_ERR"
fi
# Defect: a remedy line appears where the core gave none.
codex 'git stash drop' "$REPO"
if [ "$CX_RC" = 2 ] && ! printf '%s' "$CX_ERR" | grep -q "To go on without the user"; then
    pass "Codex: an ask without a remedy has no remedy line"
else
    fail "Codex: expected exit 2 without a remedy line, got exit $CX_RC: $CX_ERR"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
    printf '%s\n' "${ERRORS[@]}"
    exit 1
fi
exit 0
