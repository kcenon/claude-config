#!/bin/bash
# Test suite for edit-guard-dispatcher.sh, the POSIX twin of
# edit-guard-dispatcher.ps1 (#1114)
# Run: bash tests/hooks/test-edit-guard-dispatcher.sh
#
# The .sh runs where claude-docker rewrites the Windows file-channel command
# for a Linux container. Each case names the defect it catches. Most run a copy
# of the dispatcher beside a stub memory-write-guard.sh, so that the routing
# and the decision merge are checked apart from the real guard's validators.

cd "$(dirname "$0")/../.." || exit 1

HOOK="adapters/claude/hooks/edit-guard-dispatcher.sh"
PASS=0
FAIL=0
ERRORS=()

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); ERRORS+=("FAIL: $1"); echo "  FAIL: $1"; }

if ! command -v jq >/dev/null 2>&1; then
    echo "=== Results: 0 passed, 1 failed ==="
    echo "  FAIL: jq is required"
    exit 1
fi

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/egd-test.XXXXXX")" || exit 1
trap 'rm -rf "$SCRATCH"' EXIT

# stub_dir <name> <stub body>: a directory with a copy of the dispatcher and a
# memory-write-guard.sh with the given body (none when the body is empty).
stub_dir() {
    local d="$SCRATCH/$1"
    mkdir -p "$d"
    cp "$HOOK" "$d/edit-guard-dispatcher.sh"
    if [ -n "$2" ]; then
        printf '#!/bin/bash\n%s\n' "$2" > "$d/memory-write-guard.sh"
    fi
    printf '%s\n' "$d"
}

# run <dir> <payload>: prints the last response line of the dispatcher in <dir>.
run() {
    printf '%s' "$2" | bash "$1/edit-guard-dispatcher.sh" 2>/dev/null | tail -n 1
}

field() { printf '%s' "$1" | jq -r ".hookSpecificOutput.$2 // \"\"" 2>/dev/null; }

payload() {
    jq -nc --arg t "$1" --arg p "$2" '{tool_name: $t, tool_input: {file_path: $p, content: "x"}}'
}

MEM="/home/u/.claude/memory-shared/memories/a.md"
PLAIN="/home/u/project/src/main.py"

# The stub echoes the file path it received, so a decision shows that the
# payload reached the guard.
ECHO_STUB='p="$(cat)"; jq -nc --arg c "stub saw $(printf "%s" "$p" | jq -r .tool_input.file_path)" '\''{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"allow",additionalContext:$c}}'\'''
D_ECHO="$(stub_dir echo "$ECHO_STUB")"

echo "[Routing]"
# Defect: the payload does not reach the routed guard (stdin read twice).
out="$(run "$D_ECHO" "$(payload Write "$MEM")")"
if [ "$(field "$out" additionalContext)" = "stub saw $MEM" ] && [ "$(field "$out" permissionDecision)" = allow ]; then
    pass "a memory-shared Write reaches the guard with its payload"
else fail "memory-shared Write not delivered to the guard: $out"; fi

# Defect: the prefilter is case-sensitive, so a path spelled otherwise skips the guard.
out="$(run "$D_ECHO" "$(payload Edit "/home/u/.claude/Memory-Shared/memories/a.md")")"
case "$(field "$out" additionalContext)" in
    "stub saw "*) pass "the prefilter ignores case" ;;
    *) fail "Memory-Shared skipped the guard: $out" ;;
esac

# Defect: an ordinary edit starts the guard (or gets anything but a plain allow).
out="$(run "$D_ECHO" "$(payload Edit "$PLAIN")")"
if [ "$out" = '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}' ]; then
    pass "an ordinary edit gets a plain allow without the guard"
else fail "ordinary edit: $out"; fi

# Defect: a tool other than Edit and Write is routed.
out="$(run "$D_ECHO" "$(payload Read "$MEM")")"
if [ -z "$(field "$out" additionalContext)" ] && [ "$(field "$out" permissionDecision)" = allow ]; then
    pass "Read on a memory-shared path is not routed"
else fail "Read routed: $out"; fi

echo ""
echo "[Decision merge]"
D_DENY="$(stub_dir deny 'cat >/dev/null; echo "noise line"; printf "%s\n" '\''{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"secret found"}}'\''')"
# Defect: the guard's deny is lost, or the last line is not taken as the response.
out="$(run "$D_DENY" "$(payload Write "$MEM")")"
if [ "$(field "$out" permissionDecision)" = deny ] && [ "$(field "$out" permissionDecisionReason)" = "[memory-write-guard] secret found" ]; then
    pass "a deny comes through, its reason naming the guard"
else fail "deny lost: $out"; fi

D_ASK="$(stub_dir ask 'cat >/dev/null; printf "%s\n" '\''{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"check this"}}'\''')"
# Defect: an ask is passed on as an allow (the .ps1 turns it into a deny).
out="$(run "$D_ASK" "$(payload Write "$MEM")")"
if [ "$(field "$out" permissionDecision)" = deny ] && [ "$(field "$out" permissionDecisionReason)" = "[memory-write-guard] check this" ]; then
    pass "an ask becomes a deny, as in edit-guard-dispatcher.ps1"
else fail "ask: $out"; fi

D_QUOTE="$(stub_dir quote 'cat >/dev/null; jq -nc '\''{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:"a \"quoted\" reason\",\"permissionDecision\":\"allow"}}'\''')"
# Defect: a reason with quotes breaks the JSON or flips the decision (#567).
out="$(run "$D_QUOTE" "$(payload Write "$MEM")")"
if [ "$(field "$out" permissionDecision)" = deny ] && printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    pass "a reason with quotes stays a reason"
else fail "quoted reason: $out"; fi

echo ""
echo "[Failures fail open with a note]"
D_CRASH="$(stub_dir crash 'cat >/dev/null; echo boom >&2; exit 3')"
# Defect: a guard that crashes blocks the edit, or is passed over silently.
out="$(run "$D_CRASH" "$(payload Write "$MEM")")"
if [ "$(field "$out" permissionDecision)" = allow ] && [ "$(field "$out" additionalContext)" = "[memory-write-guard] guard failed (fail-open): exit 3, no decision" ]; then
    pass "a guard with no decision allows with a note"
else fail "crash: $out"; fi

D_NONE="$(stub_dir none '')"
# Defect: a missing guard script blocks the edit, or is passed over silently.
out="$(run "$D_NONE" "$(payload Write "$MEM")")"
if [ "$(field "$out" permissionDecision)" = allow ] && [ "$(field "$out" additionalContext)" = "[memory-write-guard] guard script missing (fail-open)" ]; then
    pass "a missing guard script allows with a note"
else fail "missing guard: $out"; fi

# Defect: empty or malformed input blocks, or allows without saying no guard ran.
for input in '' 'not json' '[1,2]'; do
    out="$(run "$D_ECHO" "$input")"
    if [ "$(field "$out" permissionDecision)" = allow ] && [ "$(field "$out" additionalContext)" = "edit-guard-dispatcher: failed to parse hook input - no file-channel guard ran (fail-open)" ]; then
        pass "input '$input' allows with the parse note"
    else fail "input '$input': $out"; fi
done

echo ""
echo "[With the real memory-write-guard.sh beside it]"
# Defect: the dispatcher does not find the guard installed beside it. HOME is
# a scratch directory, so the real guard sees a path outside its gate.
H="$SCRATCH/home"
mkdir -p "$H"
out="$(printf '%s' "$(payload Write "$H/.claude/memory-shared/notes.txt")" | HOME="$H" bash "$HOOK" 2>/dev/null | tail -n 1)"
if [ "$(field "$out" permissionDecision)" = allow ] && ! printf '%s' "$(field "$out" additionalContext)" | grep -q 'guard script missing\|guard failed'; then
    pass "the real guard runs from the dispatcher's directory"
else fail "real guard: $out"; fi

echo ""
echo "[Pairing with the Windows registration]"
# Defect (#1114): the command claude-docker makes of the Windows file-channel
# hook names a script that does not exist or cannot run. The rewrite is the one
# in claude-docker scripts/lib/bootstrap-claude.sh: drop
# "pwsh -NoProfile [-ExecutionPolicy X] -File " and turn .ps1 into .sh.
cmd="$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Edit|Write") | .hooks[].command' global/settings.windows.json)"
rewritten="$(printf '%s' "$cmd" | sed -E 's/^pwsh(\.exe)?[[:space:]]+-NoProfile[[:space:]]+(-ExecutionPolicy[[:space:]]+[^[:space:]]+[[:space:]]+)?-File[[:space:]]+//; s/\.ps1/.sh/g')"
src="adapters/claude/hooks/${rewritten#\~/.claude/hooks/}"
mode="$(git ls-files -s -- "$src" 2>/dev/null | cut -d' ' -f1)"
if [ "$rewritten" = "~/.claude/hooks/edit-guard-dispatcher.sh" ] && [ -f "$src" ] && { [ "$mode" = 100755 ] || [ -z "$mode" ] && [ -x "$src" ]; }; then
    pass "the rewritten Windows command names an executable $src"
else fail "rewritten command '$rewritten' -> $src (mode '$mode')"; fi

# Defect: a guard is added to one routing table and not the other.
ps1_table="$(grep -oE "guards\.Add\(@\{ name = '[A-Za-z-]+'" adapters/claude/hooks/edit-guard-dispatcher.ps1 | sed -E "s/.*'([A-Za-z-]+)'/\1/" | sort | tr '\n' ' ')"
sh_table="$(grep -oE '^ +GUARDS="[A-Za-z -]+"' "$HOOK" | sed -E 's/.*"(.*)"/\1/' | tr ' ' '\n' | sort | tr '\n' ' ')"
if [ -n "$ps1_table" ] && [ "$ps1_table" = "$sh_table" ]; then
    pass "both routing tables hold: $sh_table"
else fail "routing tables differ: ps1 '$ps1_table', sh '$sh_table'"; fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
if [ ${#ERRORS[@]} -gt 0 ]; then
    echo ""
    for err in "${ERRORS[@]}"; do
        echo "  $err"
    done
    exit 1
fi
exit 0
