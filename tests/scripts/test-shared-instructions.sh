#!/bin/bash
# test-shared-instructions.sh
# The always-on instructions from one source (#1079): core/instructions/ is
# rendered to ~/.agents/instructions.md (imported by ~/.claude/CLAUDE.md), to
# a project's AGENTS.md (imported by the template CLAUDE.md) and to Codex's
# ~/.codex/AGENTS.md. Since #1082 core/rules/ goes beside the first two, to
# ~/.agents/rules/ and .agents/rules/, and since #1080 the shared skills of
# core/skills/ to ~/.agents/skills/ and .agents/skills/. Installs run in a
# temporary HOME.
#
# Each case names the defect it catches. The Codex placement of AGENTS.md
# (ownership, verify) is in test-install-codex.sh.
#
# Run: bash tests/scripts/test-shared-instructions.sh
# Needs a writable default temp directory: the installers call bare mktemp in
# places, which the macOS Bash sandbox denies.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CODEX_LIMIT=32768

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/shared-instructions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# shellcheck disable=SC1091
. "$REPO_ROOT/scripts/lib/install-prompts.sh"

# render <global|project> <policy> <dest>
render() {
    CONTENT_LANGUAGE="$2" render_policy_tmpl "$REPO_ROOT/core/instructions/$1.md.tmpl" "$3"
}

# under_codex_limit <file>...: the combined size is below what Codex reads.
under_codex_limit() {
    local total
    total="$(cat "$@" | wc -c | tr -d ' ')"
    [ "$total" -lt "$CODEX_LIMIT" ]
}

# has_import_line <file> <line>: the line stands alone and is outside a fenced
# code block, where Claude Code would not treat it as an import.
has_import_line() {
    tr -d '\r' < "$1" | awk -v want="$2" '
        /^```/ { fenced = !fenced; next }
        !fenced && $0 == want { found = 1 }
        END { exit found ? 0 : 1 }'
}

# expand <file> [depth]: the file with each import line replaced by the file
# it names, the way Claude Code loads it (relative to the importing file, ~
# for HOME, at most four hops). An import that does not resolve prints
# MISSING-IMPORT so the caller can see it.
expand() {
    local file="$1" depth="${2:-0}" dir line target fenced=0
    dir="$(dirname "$file")"
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        case "$line" in '```'*) fenced=$((1 - fenced)) ;; esac
        if [ "$fenced" -eq 0 ] && [[ "$line" =~ ^@[^[:space:]]+$ ]] && [[ "$line" != @load:* ]]; then
            target="${line#@}"
            case "$target" in
                "~/"*) target="$HOME/${target#\~/}" ;;
                /*) ;;
                *) target="$dir/$target" ;;
            esac
            if [ -f "$target" ] && [ "$depth" -lt 4 ]; then
                expand "$target" $((depth + 1))
            else
                echo "MISSING-IMPORT $line"
            fi
        else
            printf '%s\n' "$line"
        fi
    done < "$file"
}

# routed_files <instructions file>: the rule files the table Rules Read on
# Demand names, one per line, relative to .agents/.
routed_files() {
    awk '/^## Rules Read on Demand$/ { on = 1; next } on && /^## / { on = 0 }
        on && /^\| `rules\// { split($0, a, "`"); print a[2] }' "$1"
}

# all_exist <base dir> <list file>: every listed path exists under the base.
all_exist() {
    local rel
    while IFS= read -r rel; do
        [ -f "$1/$rel" ] || { echo "    missing: $1/$rel"; return 1; }
    done < "$2"
}

# claude_rule_names: the files the installers put in .claude/rules/, from
# core/rules/ without reference/ and adapters/claude/rules/, a .md.tmpl
# rendered over its .md.
claude_rule_names() {
    {
        (cd "$REPO_ROOT/core/rules" && find . -type f ! -path './reference/*')
        (cd "$REPO_ROOT/adapters/claude/rules" && find . -type f ! -name '*.md.tmpl')
    } | sed 's|^\./||' | LC_ALL=C sort
}

# skill_names <dir>: the skill directories one level below <dir>.
skill_names() {
    (cd "$1" && find . -mindepth 2 -maxdepth 2 -name SKILL.md) | sed 's|^\./||; s|/SKILL.md$||' | LC_ALL=C sort
}

# shared_scope <claude copy dir>: the shared skills whose Claude Code copy is
# in <dir>, worked out apart from scripts/lib/shared-skills.sh.
shared_scope() {
    LC_ALL=C comm -12 <(skill_names "$REPO_ROOT/core/skills") <(skill_names "$1")
}

# same_skills <dest dir> <names file>: each named skill under <dest dir> is
# its core/skills/ directory, file for file.
same_skills() {
    local dest="$1" name
    while IFS= read -r name; do
        diff -r "$REPO_ROOT/core/skills/$name" "$dest/$name" > /dev/null || { echo "    differs: $name"; return 1; }
    done < "$2"
}

# tree_names <dir>: the files under the directory, relative to it.
tree_names() {
    (cd "$1" && find . -type f) | sed 's|^\./||' | LC_ALL=C sort
}

# contains_all <haystack file> <needle file>: every non-empty line of the
# needle occurs as a line of the haystack.
contains_all() {
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        [ -z "$line" ] && continue
        grep -qxF -- "$line" "$1" || { echo "    missing: $line"; return 1; }
    done < "$2"
}

mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/npm"
chmod +x "$WORK/bin/claude" "$WORK/bin/npm"

# run_install <home> <project dir> <policy> <args...>
run_install() {
    local h="$1" p="$2" policy="$3"
    shift 3
    env -u CODEX_HOME -u MANIFEST_PATH -u BOOTSTRAP_FORCE -u CLAUDE_MEMORY_REPO_URL \
        HOME="$h" USERPROFILE="$h" PATH="$WORK/bin:$PATH" PROJECT_DIR="$p" \
        AGENT_LANGUAGE=korean CONTENT_LANGUAGE="$policy" INSTALL_NPM=n CREATE_LOCAL=n \
        LAUNCHD_TARGET_DIR="$h/launchd-staging" SYSTEMD_USER_DIR="$h/systemd-staging" \
        INSTALL_TOOLS=claude \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1
}

echo "=== Size Codex reads ==="
# Defect: the shared text grows past project_doc_max_bytes and Codex drops
# the rest without a message (X8). Every policy renders a different phrase,
# so each is measured; the project AGENTS.md is read beside the global file.
for policy in $(all_policy_values); do
    render global "$policy" "$WORK/global-$policy.md"
    render project "$policy" "$WORK/project-$policy.md"
    check "global instructions under 32 KiB ($policy, $(wc -c < "$WORK/global-$policy.md" | tr -d ' ') bytes)" \
        "under_codex_limit '$WORK/global-$policy.md'"
    check "global + project AGENTS.md under 32 KiB ($policy)" \
        "under_codex_limit '$WORK/global-$policy.md' '$WORK/project-$policy.md'"
done
# Defect: the size check passes whatever the size, so the two cases above
# prove nothing.
head -c "$CODEX_LIMIT" /dev/zero | tr '\0' 'x' > "$WORK/at-limit.md"
check "the size check fails at the limit" "! under_codex_limit '$WORK/at-limit.md'"

echo ""
echo "=== Import lines ==="
# Defect: the template CLAUDE.md loses the import, and Claude Code, which reads
# AGENTS.md by itself only without a CLAUDE.md (C6), stops seeing the project
# rules.
check "project/CLAUDE.md imports AGENTS.md" "has_import_line '$REPO_ROOT/project/CLAUDE.md' '@AGENTS.md'"
# Defect: the global CLAUDE.md stops importing the shared instructions.
check "global/CLAUDE.md imports ~/.agents/instructions.md" \
    "has_import_line '$REPO_ROOT/global/CLAUDE.md' '@~/.agents/instructions.md'"
# Defect: the helpers the installers warn with accept an import that Claude
# Code does not load (inside a fence) or miss one it does.
printf 'x\n```\n@AGENTS.md\n```\n' > "$WORK/fenced.md"
check "an import inside a fence does not count" "! has_import_line '$WORK/fenced.md' '@AGENTS.md'"
(
    # shellcheck disable=SC1091
    . "$REPO_ROOT/scripts/install-manifest.sh"
    # shellcheck disable=SC1091
    . "$REPO_ROOT/scripts/lib/shared-instructions.sh"
    printf 'title\r\n@AGENTS.md\r\n' > "$WORK/crlf.md"
    shared_instructions_imports_agents "$WORK/crlf.md"
) && pass "the installer helper finds the import in a CRLF file" \
    || fail "the installer helper finds the import in a CRLF file"

echo ""
echo "=== Claude-only install (global and project) ==="
H="$WORK/home-a"
P="$WORK/proj-a"
mkdir -p "$H" "$P"
if run_install "$H" "$P" exclusive_bilingual --type 3 --yes; then pass "install exits 0"; else fail "install exits 0"; tail -20 "$OUT" | sed 's/^/    /'; fi
render global exclusive_bilingual "$WORK/expect-global.md"
render project exclusive_bilingual "$WORK/expect-project.md"
# Defect: the shared file is not installed, or not rendered for the policy.
check "~/.agents/instructions.md is the render for the policy" "cmp -s '$WORK/expect-global.md' '$H/.agents/instructions.md'"
check "the project AGENTS.md is the render for the policy" "cmp -s '$WORK/expect-project.md' '$P/AGENTS.md'"
# Defect: the import names a path the installer does not write, so Claude
# Code loads CLAUDE.md without the shared rules.
HOME="$H" expand "$H/.claude/CLAUDE.md" > "$WORK/loaded-global.md"
HOME="$H" expand "$P/CLAUDE.md" > "$WORK/loaded-project.md"
check "every global import resolves" "! grep -q MISSING-IMPORT '$WORK/loaded-global.md'"
check "the loaded global text holds all of the shared instructions" "contains_all '$WORK/loaded-global.md' '$WORK/expect-global.md'"
check "every project import resolves" "! grep -q MISSING-IMPORT '$WORK/loaded-project.md'"
check "the loaded project text holds all of AGENTS.md" "contains_all '$WORK/loaded-project.md' '$WORK/expect-project.md'"
# Defect: a rule that moved to the shared text is still installed as an
# always-on Claude rule, and Claude Code reads it twice.
check "the moved rule files are not installed" \
    "[ ! -e '$P/.claude/rules/core/principles.md' ] && [ ! -e '$P/.claude/rules/workflow/branching-strategy.md' ] && [ ! -e '$P/.claude/rules/workflow/git-commit-format.md' ]"
# Defect: the table names rule files the installer does not write, so a tool
# that follows it finds nothing (#1082).
routed_files "$P/AGENTS.md" > "$WORK/routed.txt"
check "the project AGENTS.md routes at least 20 rules" "[ \$(wc -l < '$WORK/routed.txt') -ge 20 ]"
check "every routed rule is installed in the project .agents/" "all_exist '$P/.agents' '$WORK/routed.txt'"
check "every routed rule is installed in ~/.agents/" "all_exist '$H/.agents' '$WORK/routed.txt'"
# Defect: the shared rule tree is installed incomplete or altered.
check "the project .agents/rules/ is core/rules/" "diff -r '$REPO_ROOT/core/rules' '$P/.agents/rules' > /dev/null"
check "~/.agents/rules/ is core/rules/" "diff -r '$REPO_ROOT/core/rules' '$H/.agents/rules' > /dev/null"
# Defect: the Claude rule tree changes with the move: a reference document
# lands in .claude/rules/ (loaded by Claude Code), or a rule drops out.
claude_rule_names > "$WORK/expect-claude-rules.txt"
tree_names "$P/.claude/rules" > "$WORK/got-claude-rules.txt"
check "the project .claude/rules/ holds the Claude rules and nothing else" \
    "cmp -s '$WORK/expect-claude-rules.txt' '$WORK/got-claude-rules.txt'"
check "the project .claude/reference/ is core/rules/reference/" \
    "diff -r '$REPO_ROOT/core/rules/reference' '$P/.claude/reference' > /dev/null"
# Defect: the Codex target is on by default.
check "a Claude-only install creates no ~/.codex" "[ ! -e '$H/.codex' ]"
# Defect: verify does not know the new files, or reports them as different.
(cd "$P" && HOME="$H" bash "$REPO_ROOT/scripts/verify.sh" < /dev/null > "$OUT" 2>&1) || true
check "verify reports the shared files in sync" \
    "grep -q 'SYNC: ~/.agents/instructions.md (rendered: exclusive_bilingual)' '$OUT' && grep -q 'SYNC: project/AGENTS.md (rendered: exclusive_bilingual)' '$OUT'"

echo ""
echo "=== Shared skills (#1080) ==="
shared_scope "$REPO_ROOT/global/skills/_internal" > "$WORK/expect-global-skills.txt"
shared_scope "$REPO_ROOT/project/.claude/skills" > "$WORK/expect-project-skills.txt"
check "the repository has global and project shared skills" \
    "[ -s '$WORK/expect-global-skills.txt' ] && [ -s '$WORK/expect-project-skills.txt' ]"
# Defect: Codex gets a skill of the other scope, a skill that directs Claude
# Code features, or misses one of the shared skills.
skill_names "$H/.agents/skills" > "$WORK/got-global-skills.txt"
skill_names "$P/.agents/skills" > "$WORK/got-project-skills.txt"
check "~/.agents/skills/ holds the global shared skills and no other" \
    "cmp -s '$WORK/expect-global-skills.txt' '$WORK/got-global-skills.txt'"
check "the project .agents/skills/ holds the project shared skills and no other" \
    "cmp -s '$WORK/expect-project-skills.txt' '$WORK/got-project-skills.txt'"
# Defect: a shared skill is installed altered or without its Codex policy file.
check "each skill in ~/.agents/skills/ is its core/skills/ directory" \
    "same_skills '$H/.agents/skills' '$WORK/expect-global-skills.txt'"
check "each skill in the project .agents/skills/ is its core/skills/ directory" \
    "same_skills '$P/.agents/skills' '$WORK/expect-project-skills.txt'"
check "a hidden shared skill carries its Codex policy" \
    "grep -qx '  allow_implicit_invocation: false' '$H/.agents/skills/ci-fix/agents/openai.yaml'"
# Defect: the Claude Code skills change with the move: a Codex file lands in
# them, or they stop being the generated copies.
check "~/.claude/skills/ is global/skills/" "diff -r '$REPO_ROOT/global/skills' '$H/.claude/skills' > /dev/null"
check "the project .claude/skills/ is project/.claude/skills/" \
    "diff -r '$REPO_ROOT/project/.claude/skills' '$P/.claude/skills' > /dev/null"
# Defect: verify does not compare the shared skills, so a stale copy passes.
check "verify reports the shared skills in sync" \
    "grep -q 'SYNC: ~/.agents/skills/ci-fix/SKILL.md' '$OUT' && grep -q 'SYNC: project/.agents/skills/git-status/agents/openai.yaml' '$OUT'"
printf 'edited\n' >> "$H/.agents/skills/ci-fix/SKILL.md"
(cd "$P" && HOME="$H" bash "$REPO_ROOT/scripts/verify.sh" < /dev/null > "$OUT" 2>&1) || true
check "verify names a changed shared skill" "grep -q 'DIFF: ~/.agents/skills/ci-fix/SKILL.md' '$OUT'"
# Undo the edit: the reinstalls below expect an unedited install.
cp "$REPO_ROOT/core/skills/ci-fix/SKILL.md" "$H/.agents/skills/ci-fix/SKILL.md"

echo ""
echo "=== Reinstall over an install of the previous layout ==="
# The previous release installed the always-on rules as Claude rule files and
# tracked them in the project manifest. Defect: a reinstall leaves them, and
# Claude Code reads each rule twice (rule file and AGENTS.md).
mkdir -p "$P/.claude/rules/core"
printf -- '---\nalwaysApply: true\n---\n\n# Core Principles\n' > "$P/.claude/rules/core/principles.md"
python3 - "$P/.claude/.install-manifest.json" "$(shasum -a 256 "$P/.claude/rules/core/principles.md" 2> /dev/null | cut -d' ' -f1 || sha256sum "$P/.claude/rules/core/principles.md" | cut -d' ' -f1)" << 'PY'
import json, sys
p, sha = sys.argv[1], sys.argv[2]
m = json.load(open(p))
m["files"][".claude/rules/core/principles.md"] = sha
json.dump(m, open(p, "w"), indent=2, sort_keys=True)
PY
run_install "$H" "$P" exclusive_bilingual --type 3 --yes || fail "reinstall exits 0"
check "an unedited rule file of the previous layout is pruned" "[ ! -e '$P/.claude/rules/core/principles.md' ]"
check "a reinstall asks nothing" "! grep -q 'Local changes detected' '$OUT'"

echo ""
echo "=== Reinstall after a rule left core/rules/ ==="
# Defect: a rule removed from the source stays in ~/.agents/rules/ for good,
# because nothing prunes the shared manifest; a rule the user edited must stay.
H3="$WORK/home-prune"
P5="$WORK/proj-prune"
mkdir -p "$H3" "$P5"
run_install "$H3" "$P5" english --type 3 --yes || fail "install for the prune case exits 0"
printf 'retired\n' > "$H3/.agents/rules/retired.md"
printf 'mine\n' > "$H3/.agents/rules/edited.md"
python3 - "$H3/.agents/.install-manifest.json" "$H3/.agents/rules" << 'PY'
import hashlib, json, sys
p, base = sys.argv[1], sys.argv[2]
m = json.load(open(p))
m["files"]["rules/retired.md"] = hashlib.sha256(open(base + "/retired.md", "rb").read()).hexdigest()
m["files"]["rules/edited.md"] = hashlib.sha256(b"upstream\n").hexdigest()
json.dump(m, open(p, "w"), indent=2, sort_keys=True)
PY
run_install "$H3" "$P5" english --type 3 --yes || fail "reinstall for the prune case exits 0"
check "an unedited rule the source dropped is removed from ~/.agents/rules/" "[ ! -e '$H3/.agents/rules/retired.md' ]"
check "an edited rule the source dropped is kept" "grep -qx mine '$H3/.agents/rules/edited.md'"
check "the instructions survive the prune" "[ -f '$H3/.agents/instructions.md' ]"

echo ""
echo "=== A project with its own CLAUDE.md and AGENTS.md ==="
P2="$WORK/proj-own"
mkdir -p "$P2"
printf '# My project\n\nOwn rules.\n' > "$P2/CLAUDE.md"
printf '# My agents file\n' > "$P2/AGENTS.md"
cp "$P2/CLAUDE.md" "$WORK/own-claude.md"
cp "$P2/AGENTS.md" "$WORK/own-agents.md"
run_install "$H" "$P2" english --type 2 --yes || fail "project install exits 0"
# Defect: the installer overwrites files the user wrote.
check "a CLAUDE.md the user wrote is kept" "cmp -s '$WORK/own-claude.md' '$P2/CLAUDE.md'"
check "an AGENTS.md the user wrote is kept" "cmp -s '$WORK/own-agents.md' '$P2/AGENTS.md'"
# Defect: Claude Code silently reads none of the shared project rules, because
# the kept CLAUDE.md does not import AGENTS.md, and nobody is told.
check "the install says to add the import line" "grep -q 'Add this line to $P2/CLAUDE.md: @AGENTS.md' '$OUT'"

echo ""
echo "=== init-project.sh ==="
P3="$WORK/proj-init"
P4="$WORK/proj-init-own"
mkdir -p "$P3" "$P4"
printf '# Mine\n' > "$P4/CLAUDE.md"
# Defect: the minimal profile leaves out AGENTS.md, so its CLAUDE.md imports
# a file that does not exist.
bash "$REPO_ROOT/scripts/init-project.sh" "$P3" --profile minimal --no-hooks > "$OUT" 2>&1 || fail "init-project exits 0"
check "init-project copies AGENTS.md with the minimal profile" "cmp -s '$REPO_ROOT/project/AGENTS.md' '$P3/AGENTS.md'"
check "init-project gives no import warning for the template CLAUDE.md" "! grep -q 'does not import AGENTS.md' '$OUT'"
# Defect: the minimal profile copies an AGENTS.md whose table names files it
# does not copy.
routed_files "$P3/AGENTS.md" > "$WORK/routed-init.txt"
check "init-project copies every rule the table names to .agents/rules/" "all_exist '$P3/.agents' '$WORK/routed-init.txt'"
bash "$REPO_ROOT/scripts/init-project.sh" "$P4" --profile minimal --no-hooks > "$OUT" 2>&1 || fail "init-project over an own CLAUDE.md exits 0"
check "init-project keeps an own CLAUDE.md and says to add the import" \
    "grep -qx '# Mine' '$P4/CLAUDE.md' && grep -q 'Add this line to .*/proj-init-own/CLAUDE.md: @AGENTS.md' '$OUT'"
# Defect: the full profile gives Claude Code the project skills and every
# other agent none of them (#1080).
P5="$WORK/proj-init-full"
mkdir -p "$P5"
bash "$REPO_ROOT/scripts/init-project.sh" "$P5" --profile full --no-hooks > "$OUT" 2>&1 || fail "init-project --profile full exits 0"
skill_names "$P5/.agents/skills" > "$WORK/got-init-skills.txt"
check "init-project --profile full copies the project shared skills to .agents/skills/" \
    "cmp -s '$WORK/expect-project-skills.txt' '$WORK/got-init-skills.txt' && same_skills '$P5/.agents/skills' '$WORK/expect-project-skills.txt'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
