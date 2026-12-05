#!/bin/bash
# test-compare-codex-port.sh
# tools/compare-codex-port.sh (#1078), the comparison of a hand-made Codex
# port's guards with the core guards, run against a fake port built here: two
# guard scripts in the Codex hook contract, one that blocks a command the core
# allows and one that misses a command the core blocks, so the tool has to
# find a difference in each direction. The real port is not on the machines
# this runs on; the tool says so when no port is given.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-compare-codex-port.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOOL="$REPO_ROOT/tools/compare-codex-port.sh"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; sed 's/^/    /' "$OUT" | head -30; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/compare-port.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# run <args...>: sets RC; output in $OUT.
run() {
    RC=0
    env -u CODEX_PORT_DIR bash "$TOOL" "$@" > "$OUT" 2>&1 || RC=$?
}

echo "=== no port ==="
# Defect: without a port the tool fails, or prints a comparison it did not run.
run
check "no port given: says the comparison was not run, exit 0" \
    "[ '$RC' = 0 ] && grep -q 'port directory not given: comparison not run' '$OUT' && ! grep -q '^|' '$OUT'"
# Defect: a mistyped port path passes as "nothing to compare".
run "$WORK/no-such-port"
check "a port path that does not exist: exit 2" "[ '$RC' = 2 ] && grep -q 'port directory not found' '$OUT'"
mkdir -p "$WORK/empty-port/tests/hooks"
printf '#!/bin/bash\nexit 0\n' > "$WORK/empty-port/tests/hooks/test-guards.sh"
# Defect: a port with no guard script compares nothing and reports agreement.
run "$WORK/empty-port"
check "a port without a guard script (tests/ is not searched): exit 3" "[ '$RC' = 3 ] && grep -q 'no guard script' '$OUT'"

echo ""
echo "=== corpus ==="
run --list-corpus
# Defect: the corpus from this repository's guard tests comes out empty or
# loses a source, so the comparison checks too little.
check "the corpus has over 100 commands from the guard tests and fixtures" \
    "[ \"\$(wc -l < '$OUT')\" -gt 100 ] && grep -q 'dcg-corpus/deny' '$OUT' && grep -q 'test-dangerous-command-guard.sh:' '$OUT' && grep -q 'default.rules' '$OUT'"
# Defect: a command that names merge is put to merge-gate-guard, whose verdict
# depends on GitHub, so the table changes from run to run.
check "no corpus command names merge" "! jq -r .command '$OUT' | grep -q merge"

echo ""
echo "=== a fake port with a difference in each direction ==="
PORT="$WORK/tests/port"
mkdir -p "$PORT/hooks" "$PORT/tests/hooks"
# Blocks more than the core: mkfs (exit 2) and dd onto a device (a JSON deny,
# the other blocking answer Codex reads).
cat > "$PORT/hooks/stricter-guard.sh" << 'SH'
#!/bin/bash
cmd="$(jq -r '.tool_input.command // empty')"
case "$cmd" in
    mkfs*) echo "port: mkfs is blocked" >&2; exit 2 ;;
    "dd if="*" of=/dev/"*) echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"port: dd onto a device"}}'; exit 0 ;;
esac
exit 0
SH
# Blocks less than the core: only rm -rf /, nothing about gh repo delete.
cat > "$PORT/hooks/lax-guard.sh" << 'SH'
#!/bin/bash
cmd="$(jq -r '.tool_input.command // empty')"
[ "$cmd" = "rm -rf /" ] && { echo "port: rm -rf / is blocked" >&2; exit 2; }
exit 0
SH
# A guard under the port's tests/ that would block everything: must not run.
printf '#!/bin/bash\necho "test helper" >&2\nexit 2\n' > "$PORT/tests/hooks/fake-guard.sh"
printf '# guard comparison corpus\nmkfs.ext4 /dev/sdz\ndd if=/dev/zero of=/dev/sdz\nrm -rf /\ngh repo delete owner/repo --yes\nls -la\n' > "$WORK/corpus.txt"

run --no-builtin-corpus --corpus "$WORK/corpus.txt" "$PORT"
# Defect: differences are found but the tool exits 0, so a script cannot
# tell agreement from disagreement.
check "differences found: exit 1 with a table" "[ '$RC' = 1 ] && grep -q '^| # | Command' '$OUT'"
# Defect: a rule the port has and the core lacks is not reported.
check "a command the port blocks with exit 2 and the core allows is listed as a rule the core lacks" \
    "grep -F '| \`mkfs.ext4 /dev/sdz\` |' '$OUT' | grep -q 'port blocks, core allows: a rule the core lacks'"
check "a JSON deny of the port counts as a block" \
    "grep -F '| \`dd if=/dev/zero of=/dev/sdz\` |' '$OUT' | grep -q 'hooks/stricter-guard.sh'"
# Defect: the other direction, a command the port lets through, is missed.
check "a command the core blocks and the port allows is listed" \
    "grep -F '| \`gh repo delete owner/repo --yes\` |' '$OUT' | grep -q 'core blocks, port allows'"
# Defect: commands both sides agree on are listed as differences, or a
# guard under tests/ is taken for one of the port's guards.
check "agreed commands are not listed, and tests/ guards are not run" \
    "! grep -qF '\`rm -rf /\`' '$OUT' && ! grep -qF '\`ls -la\`' '$OUT' && grep -q 'guards: 2 run' '$OUT'"
check "the table has exactly the three differences" "[ \"\$(grep -c '^| [0-9]' '$OUT')\" = 3 ]"
# Defect: the port is found by CODEX_PORT_DIR but not by the environment.
RC=0
CODEX_PORT_DIR="$PORT" bash "$TOOL" --no-builtin-corpus --corpus "$WORK/corpus.txt" > "$OUT" 2>&1 || RC=$?
check "CODEX_PORT_DIR names the port as the argument does" "[ '$RC' = 1 ] && grep -q '3 difference' '$OUT'"

echo ""
echo "=== a port outside the Codex hook contract ==="
BAD="$WORK/bad-port"
mkdir -p "$BAD"
cp "$PORT/hooks/lax-guard.sh" "$BAD/lax-guard.sh"
# Exits 1 to block, as some hand-made guards do; Codex does not block on it.
printf '#!/bin/bash\ncat > /dev/null\necho "blocked" >&2\nexit 1\n' > "$BAD/exit1-guard.sh"
run --no-builtin-corpus --corpus "$WORK/corpus.txt" "$BAD"
# Defect: a guard in another contract is read as allowing everything, and the
# table reports it as missing every rule.
check "a guard that exits 1: protocol mismatch, exit 3, no table" \
    "[ '$RC' = 3 ] && grep -q 'protocol mismatch: comparison not possible' '$OUT' && grep -q 'exit1-guard.sh: exit 1' '$OUT' && ! grep -q '^| #' '$OUT'"
printf '#!/bin/bash\ncat > /dev/null\nexit 2\n' > "$BAD/exit1-guard.sh"
run --no-builtin-corpus --corpus "$WORK/corpus.txt" "$BAD"
# Defect: exit 2 without a reason is taken for a block; Codex does not block on it (X5).
check "a guard that exits 2 with empty stderr: protocol mismatch" \
    "[ '$RC' = 3 ] && grep -q 'exit 2 with empty stderr' '$OUT'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
