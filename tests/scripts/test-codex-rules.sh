#!/bin/bash
# test-codex-rules.sh
# The Codex command rules adapters/codex/rules/default.rules (#1078) against
# the two things that judge the same commands:
#   1. the core guards, through the Codex entry adapters/codex/hooks/
#      pre-tool-use.sh: every command a rule forbids must be blocked by the
#      guards too, so the rules never stop what the guards allow;
#   2. Codex itself, with `codex execpolicy check`: the file loads, each match
#      example is forbidden and each not_match example is not. Where codex is
#      not installed (CI) these cases print "codex not found: not run" and are
#      not counted; the grammar is checked without Codex by
#      tests/scripts/test_codex_config.py.
# CODEX_BIN names the codex to use; else codex on PATH. It runs with a
# temporary CODEX_HOME and HOME, and execpolicy check calls no model.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-codex-rules.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RULES="$REPO_ROOT/adapters/codex/rules/default.rules"
ENTRY="$REPO_ROOT/adapters/codex/hooks/pre-tool-use.sh"

PASS=0
FAIL=0
NOT_RUN=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/codex-rules.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The examples of each rule, one per line: <kind><TAB><decision><TAB><command>.
python3 - "$RULES" > "$WORK/examples" << 'PY' || { echo "  FAIL: the rules file could not be read"; exit 1; }
import ast, sys
tree = ast.parse(open(sys.argv[1], encoding="utf-8").read())
for stmt in tree.body:
    args = {kw.arg: ast.literal_eval(kw.value) for kw in stmt.value.keywords}
    for kind in ("match", "not_match"):
        for cmd in args.get(kind, []):
            print(f"{kind}\t{args.get('decision', 'allow')}\t{cmd}")
PY

echo "=== the guards block every command a rule forbids ==="
# A directory outside any git work tree, as the guard suites use.
mkdir -p "$WORK/cwd"
n=0
while IFS=$'\t' read -r kind decision cmd; do
    [ "$kind" = match ] && [ "$decision" = forbidden ] || continue
    n=$((n + 1))
    rc=0
    jq -nc --arg c "$cmd" --arg d "$WORK/cwd" \
        '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' \
        | bash "$ENTRY" > /dev/null 2> "$WORK/err" || rc=$?
    # Defect: a rule forbids a command the guards allow, so Codex and Claude
    # Code disagree on it, or the rule claims a block the guards do not make.
    if [ "$rc" = 2 ] && [ -s "$WORK/err" ]; then
        pass "blocked by the guards too: $cmd"
    else
        fail "the guards do not block a command a rule forbids (exit $rc): $cmd"
    fi
done < "$WORK/examples"
# Defect: the examples were not read, so the loop above checked nothing.
if [ "$n" -gt 0 ]; then pass "$n forbidden examples were checked"; else fail "no forbidden example was read"; fi

echo ""
echo "=== codex execpolicy check ==="
CODEX="${CODEX_BIN:-$(command -v codex 2> /dev/null || true)}"
if [ -z "$CODEX" ] || ! [ -x "$CODEX" ]; then
    echo "  codex not found: not run"
    NOT_RUN=1
else
    mkdir -p "$WORK/codex-home" "$WORK/home"
    cx() { env CODEX_HOME="$WORK/codex-home" HOME="$WORK/home" "$CODEX" "$@"; }
    echo "  using $CODEX ($(cx --version 2> /dev/null))"
    # Defect: Codex refuses the file (bad grammar, or an example that
    # contradicts its rule), so none of the rules applies.
    if cx execpolicy check --rules "$RULES" -- true > "$WORK/out" 2>&1; then
        pass "codex loads the rules file"
    else
        fail "codex refuses the rules file: $(head -c 400 "$WORK/out")"
    fi
    while IFS=$'\t' read -r kind decision cmd; do
        # shellcheck disable=SC2086 # the example is split into words on purpose
        set -f
        words=($cmd)
        set +f
        cx execpolicy check --rules "$RULES" -- "${words[@]}" > "$WORK/out" 2>&1
        got="$(jq -r '.decision // "none"' "$WORK/out" 2> /dev/null || echo error)"
        if [ "$kind" = match ]; then
            # Defect: Codex does not apply the decision the rule declares.
            if [ "$got" = "$decision" ]; then pass "codex: $decision: $cmd"; else fail "codex: expected $decision, got $got: $cmd"; fi
        else
            # Defect: a rule catches a command it should leave alone.
            if [ "$got" = none ]; then pass "codex: no rule matches: $cmd"; else fail "codex: expected no match, got $got: $cmd"; fi
        fi
    done < "$WORK/examples"
fi

echo ""
[ "$NOT_RUN" = 0 ] || echo "  (the codex cases were not run; they are not counted)"
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
