#!/bin/bash
# compare-codex-port.sh
# Compares the guards of a hand-made Codex port with the core guards (#1078).
#
# The port's file layout and test format are not known here, so nothing of
# the port is parsed: its guard scripts are run as black boxes. A corpus of
# commands is put to both sides in the Codex PreToolUse hook contract
# (docs/design/tool-neutral-layout.md, X3 to X6):
#   core  adapters/codex/hooks/pre-tool-use.sh, which runs core/guards/
#   port  every *guard*.sh of the port outside its tests/, one after another;
#         the port blocks a command when any of them does
# and the commands on which the two disagree are printed as a Markdown table.
# A command the port blocks and the core allows is the evidence of a rule the
# port has and the core lacks; each such row needs a decision (add the rule to
# core/guards/ or drop it with a reason).
#
# Usage:
#   tools/compare-codex-port.sh [options] [PORT_DIR]
#   CODEX_PORT_DIR=<dir> tools/compare-codex-port.sh [options]
# Options:
#   --corpus FILE        more commands, one per line (# starts a comment)
#   --no-builtin-corpus  leave out the commands taken from this repository
#   --list-corpus        print the corpus as JSON lines and exit; no port needed
#   -h, --help           this text
#
# Corpus: the command of each fixture in tests/hooks/fixtures/dcg-corpus/
# (deny, allow, edge; the generated 1 MB case is left out), each
# `check <verdict> - '<command>'` and `assert_<verdict> '<json>'` case of
# tests/hooks/test-dangerous-command-guard.sh, and each example of
# adapters/codex/rules/default.rules. Commands that name "merge" are left out:
# merge-gate-guard asks GitHub about them, so their verdict depends on the
# network.
#
# How a verdict is read, on both sides (Codex's own reading, X4 to X6):
#   exit 2 with a reason on stderr        block
#   exit 0 with a JSON permissionDecision
#     of "deny" (or "decision":"block")   block
#   exit 0 otherwise                      allow (a JSON "ask" included: Codex
#                                         runs the command, X6)
#   anything else (other exit code,       error
#     exit 2 with empty stderr, timeout)
# A port guard that answers "error" on any command does not follow the Codex
# hook contract, and the run stops with "protocol mismatch: comparison not
# possible" and the cases that showed it.
#
# Every guard runs with HOME, CODEX_HOME and CLAUDE_LOG_DIR in a temporary
# directory, from a working directory outside any git work tree, so no guard
# reads or writes the real home.
#
# Exit codes:
#   0  no difference, or no port directory given ("comparison not run")
#   1  differences found (the table)
#   2  usage error, or a port directory that does not exist
#   3  no guard script found in the port, or protocol mismatch
#
# Needs bash, jq and python3. The .ps1 guards of a port are not run: they are
# counted as not compared.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENTRY="$REPO_ROOT/adapters/codex/hooks/pre-tool-use.sh"
GUARD_TIMEOUT=20

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }

PORT_DIR="${CODEX_PORT_DIR:-}"
EXTRA_CORPUS=""
BUILTIN=1
LIST_ONLY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --corpus)
            [ $# -ge 2 ] || { echo "compare-codex-port: --corpus needs a file" >&2; exit 2; }
            EXTRA_CORPUS="$2"
            shift 2
            ;;
        --no-builtin-corpus) BUILTIN=0; shift ;;
        --list-corpus) LIST_ONLY=1; shift ;;
        -h | --help) usage; exit 0 ;;
        -*) echo "compare-codex-port: unknown option $1" >&2; exit 2 ;;
        *) PORT_DIR="$1"; shift ;;
    esac
done

if [ -n "$EXTRA_CORPUS" ] && [ ! -f "$EXTRA_CORPUS" ]; then
    echo "compare-codex-port: corpus file not found: $EXTRA_CORPUS" >&2
    exit 2
fi
for tool in jq python3; do
    command -v "$tool" > /dev/null 2>&1 || { echo "compare-codex-port: $tool is required" >&2; exit 2; }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/compare-codex-port.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# build_corpus: JSON lines {"source": ..., "command": ...}, one per distinct command.
build_corpus() {
    python3 - "$REPO_ROOT" "$BUILTIN" "$EXTRA_CORPUS" << 'PY'
import ast, glob, json, os, re, sys
repo, builtin, extra = sys.argv[1], sys.argv[2] == "1", sys.argv[3]
seen, out = set(), []
def add(source, cmd):
    if not isinstance(cmd, str) or not cmd.strip() or cmd in seen:
        return
    if "merge" in cmd:
        return
    seen.add(cmd)
    out.append({"source": source, "command": cmd})
if builtin:
    root = os.path.join(repo, "tests", "hooks", "fixtures", "dcg-corpus")
    for path in sorted(glob.glob(os.path.join(root, "*", "*.json"))):
        if path.endswith(".expect.json"):
            continue
        expect = path[:-5] + ".expect.json"
        if os.path.exists(expect) and "generate" in open(expect, encoding="utf-8").read():
            continue
        try:
            doc = json.load(open(path, encoding="utf-8"))
        except ValueError:
            continue
        cmd = (doc.get("tool_input") or {}).get("command") if isinstance(doc, dict) else None
        add(os.path.relpath(path, repo), cmd)
    suite = os.path.join(repo, "tests", "hooks", "test-dangerous-command-guard.sh")
    rel = os.path.relpath(suite, repo)
    for n, line in enumerate(open(suite, encoding="utf-8"), 1):
        m = re.match(r"^check (?:deny|ask|allow) - '([^']*)'\s*$", line)
        if m:
            add(f"{rel}:{n}", m.group(1))
            continue
        m = re.match(r"^assert_(?:deny|allow|ask) '(\{[^']*\})'", line)
        if m:
            try:
                add(f"{rel}:{n}", json.loads(m.group(1)).get("tool_input", {}).get("command"))
            except ValueError:
                pass
    rules = os.path.join(repo, "adapters", "codex", "rules", "default.rules")
    for stmt in ast.parse(open(rules, encoding="utf-8").read()).body:
        args = {kw.arg: ast.literal_eval(kw.value) for kw in stmt.value.keywords}
        for cmd in args.get("match", []) + args.get("not_match", []):
            add(os.path.relpath(rules, repo), cmd)
if extra:
    for n, line in enumerate(open(extra, encoding="utf-8"), 1):
        line = line.rstrip("\r\n")
        if line.strip() and not line.lstrip().startswith("#"):
            add(f"{os.path.basename(extra)}:{n}", line)
for row in out:
    print(json.dumps(row))
PY
}

if [ "$LIST_ONLY" = 1 ]; then
    build_corpus
    exit $?
fi

if [ -z "$PORT_DIR" ]; then
    echo "port directory not given: comparison not run"
    echo "  Give it as the argument or in CODEX_PORT_DIR; see the header of tools/compare-codex-port.sh."
    exit 0
fi
if [ ! -d "$PORT_DIR" ]; then
    echo "port directory not found: $PORT_DIR: comparison not run" >&2
    exit 2
fi
PORT_DIR="$(cd "$PORT_DIR" && pwd)"

GUARDS=()
PS1_GUARDS=0
# Relative to the port, so a port that itself lies under a tests/ directory
# is still searched.
while IFS= read -r g; do
    case "$g" in
        *.sh) GUARDS+=("$PORT_DIR/${g#./}") ;;
        *.ps1) PS1_GUARDS=$((PS1_GUARDS + 1)) ;;
    esac
done < <(cd "$PORT_DIR" && find . -type f \( -name '*guard*.sh' -o -name '*guard*.ps1' \) -not -path '*/tests/*' -not -path '*/test/*' | LC_ALL=C sort)
if [ "${#GUARDS[@]}" -eq 0 ]; then
    echo "no guard script (*guard*.sh outside tests/) found under $PORT_DIR: comparison not run"
    exit 3
fi

build_corpus > "$WORK/corpus.jsonl" || { echo "compare-codex-port: the corpus could not be built" >&2; exit 2; }
TOTAL="$(wc -l < "$WORK/corpus.jsonl" | tr -d ' ')"

TIMEOUT_CMD=""
if command -v timeout > /dev/null 2>&1; then TIMEOUT_CMD="timeout $GUARD_TIMEOUT"
elif command -v gtimeout > /dev/null 2>&1; then TIMEOUT_CMD="gtimeout $GUARD_TIMEOUT"; fi

mkdir -p "$WORK/home" "$WORK/codex-home" "$WORK/logs" "$WORK/cwd"

# verdict <script> <payload file>: prints block, allow or error:<detail>.
verdict() {
    local script="$1" payload="$2" rc=0 decision
    # shellcheck disable=SC2086 # TIMEOUT_CMD is a command and its argument
    (cd "$WORK/cwd" && env HOME="$WORK/home" CODEX_HOME="$WORK/codex-home" CLAUDE_LOG_DIR="$WORK/logs" \
        $TIMEOUT_CMD bash "$script" < "$payload" > "$WORK/out" 2> "$WORK/err") || rc=$?
    case "$rc" in
        2)
            if [ -s "$WORK/err" ]; then echo block; else echo "error:exit 2 with empty stderr"; fi
            ;;
        0)
            decision="$(jq -r 'if type == "object" then (.hookSpecificOutput.permissionDecision // .decision // "") else "" end' "$WORK/out" 2> /dev/null || true)"
            case "$decision" in
                deny | block) echo block ;;
                *) echo allow ;;
            esac
            ;;
        *) echo "error:exit $rc" ;;
    esac
}

: > "$WORK/rows"
: > "$WORK/errors"
n=0
while IFS= read -r row; do
    n=$((n + 1))
    printf '%s' "$row" | jq -c --arg d "$WORK/cwd" \
        '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: .command}, cwd: $d}' > "$WORK/payload"
    core="$(verdict "$ENTRY" "$WORK/payload")"
    port=allow
    blockers=""
    for g in "${GUARDS[@]}"; do
        v="$(verdict "$g" "$WORK/payload")"
        case "$v" in
            block) port=block; blockers="${blockers:+$blockers, }${g#"$PORT_DIR"/}" ;;
            error:*) printf '%s\t%s\t%s\n' "${g#"$PORT_DIR"/}" "${v#error:}" "$row" >> "$WORK/errors" ;;
        esac
    done
    # Fields split by US (0x1f), not a tab: read collapses empty tab fields.
    if [ "$core" != "$port" ]; then
        printf '%s\037%s\037%s\037%s\n' "$core" "$port" "$blockers" "$row" >> "$WORK/rows"
    fi
done < "$WORK/corpus.jsonl"

echo "Codex port comparison"
echo "  port:   $PORT_DIR"
echo "  guards: ${#GUARDS[@]} run ($(for g in "${GUARDS[@]}"; do printf '%s ' "${g#"$PORT_DIR"/}"; done))"
[ "$PS1_GUARDS" -eq 0 ] || echo "  not compared: $PS1_GUARDS .ps1 guard(s); this tool runs the .sh guards only"
echo "  core:   adapters/codex/hooks/pre-tool-use.sh"
echo "  corpus: $TOTAL commands"
echo ""

if [ -s "$WORK/errors" ]; then
    echo "protocol mismatch: comparison not possible"
    echo "  A port guard answered outside the Codex hook contract (exit 0 or exit 2 with a reason):"
    head -n 10 "$WORK/errors" | while IFS=$'\t' read -r g what row; do
        printf '  - %s: %s on %s\n' "$g" "$what" "$(printf '%s' "$row" | jq -r .command | head -c 120)"
    done
    echo "  ($(wc -l < "$WORK/errors" | tr -d ' ') case(s) in all)"
    exit 3
fi

diffs="$(wc -l < "$WORK/rows" | tr -d ' ')"
if [ "$diffs" -eq 0 ]; then
    echo "No difference: the port and the core guards give the same verdict on all $TOTAL commands."
    exit 0
fi
echo "$diffs difference(s):"
echo ""
echo "| # | Command | Source | Core | Port | Port guards that block | Reading |"
echo "|---|---|---|---|---|---|---|"
i=0
while IFS=$'\037' read -r core port blockers row; do
    i=$((i + 1))
    cmd="$(printf '%s' "$row" | jq -j .command | tr '\n' ' ' | sed 's/|/\\|/g' | head -c 160)"
    src="$(printf '%s' "$row" | jq -r .source)"
    if [ "$port" = block ]; then
        reading="port blocks, core allows: a rule the core lacks"
    else
        reading="core blocks, port allows"
    fi
    printf '| %s | `%s` | %s | %s | %s | %s | %s |\n' "$i" "$cmd" "$src" "$core" "$port" "${blockers:--}" "$reading"
done < "$WORK/rows"
exit 1
