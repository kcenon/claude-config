#!/bin/bash
# test-install-tools.sh
# The tool selection of scripts/install.sh and scripts/verify.sh (#1083), in
# temporary HOMEs: the shared tree in ~/.agents is installed once and each
# chosen tool's adapter on top of it, verify reports per tool, and one tool
# can be uninstalled without touching ~/.agents or the other tool.
#
# PATH is a copy of the caller's PATH without claude, codex (and, where a case
# says so, jq), plus the fake commands a case puts in front, so what "found on
# this machine" means does not depend on the machine running the test.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-install-tools.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; return 1; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-tools.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# mirror_path <dir> <excluded name>...: links every command on PATH into
# <dir>, except the excluded names; the first one found wins, as on PATH.
mirror_path() {
    local dir="$1" p f n x skip
    shift
    mkdir -p "$dir"
    local IFS=:
    for p in $PATH; do
        [ -d "$p" ] || continue
        for f in "$p"/*; do
            n="${f##*/}"
            skip=0
            for x in "$@"; do [ "$n" = "$x" ] && skip=1; done
            [ "$skip" = 0 ] && [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n"
        done
    done
}
mirror_path "$WORK/sys" claude codex
mirror_path "$WORK/sys-nojq" claude codex jq

mkdir -p "$WORK/claude-bin" "$WORK/codex-bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/claude-bin/claude"
printf '#!/bin/sh\necho "codex test"\n' > "$WORK/codex-bin/codex"
printf '#!/bin/sh\nexit 0\n' > "$WORK/claude-bin/npm"
chmod +x "$WORK/claude-bin/claude" "$WORK/codex-bin/codex" "$WORK/claude-bin/npm"

new_home() {
    local h="$WORK/$1 home"
    mkdir -p "$h"
    printf '%s\n' "$h"
}

# TPATH is the PATH of the next run; LANG_ENV its content-language setting.
TPATH="$WORK/claude-bin:$WORK/sys"
LANG_ENV="CONTENT_LANGUAGE=english"

# run_install <home> <args...>: sets RC.
run_install() {
    local h="$1"
    shift
    RC=0
    env -u CODEX_HOME -u INSTALL_TOOLS -u INSTALL_CODEX -u UNINSTALL_TOOL -u INSTALL_TYPE -u CONTENT_LANGUAGE \
        HOME="$h" USERPROFILE="$h" PATH="$TPATH" $LANG_ENV \
        AGENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1 || RC=$?
}

# run_verify <home> <args...>: sets VRC.
run_verify() {
    local h="$1"
    shift
    VRC=0
    env -u CODEX_HOME HOME="$h" PATH="$TPATH" bash "$REPO_ROOT/scripts/verify.sh" "$@" > "$OUT" 2>&1 || VRC=$?
}

if command -v sha256sum > /dev/null 2>&1; then HASH=(sha256sum); else HASH=(shasum -a 256); fi

# digest <dir> [<excluded top-level path>...]: every file below <dir> with its
# hash, sorted. Library/Caches is where macOS python keeps its own cache.
digest() {
    local d="$1" x args=()
    shift
    for x in "$@" Library/Caches; do args+=(-path "./$x" -prune -o); done
    (cd "$d" && find . "${args[@]}" -type f -print | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s %s\n' "$("${HASH[@]}" "$f" | cut -d' ' -f1)" "$f"
    done)
}

show_out() { sed 's/^/    /' "$OUT" | tail -30; }

echo "=== Tool list and detection (install-prompts.sh) ==="
(
    # shellcheck disable=SC1091
    . "$REPO_ROOT/scripts/lib/install-prompts.sh"
    H="$(new_home detect)"
    # Defect: a list in another order or case installs the adapters in another
    # order, or twice.
    [ "$(normalize_install_tools ' Codex,claude,codex')" = "claude,codex" ] && echo ok1
    # Defect: a misspelt tool installs nothing and says nothing.
    normalize_install_tools "claude,gemini" > /dev/null 2>&1 || echo ok2
    normalize_install_tools "," > /dev/null 2>&1 || echo ok3
    # Defect: the default is not "the tools found", or not Claude Code when
    # none is found.
    [ "$(HOME="$H" PATH="$WORK/sys" detect_install_tools)" = "claude" ] && echo ok4
    [ "$(HOME="$H" PATH="$WORK/codex-bin:$WORK/sys" detect_install_tools)" = "codex" ] && echo ok5
    [ "$(HOME="$H" PATH="$WORK/claude-bin:$WORK/codex-bin:$WORK/sys" detect_install_tools)" = "claude,codex" ] && echo ok6
    # Defect: a reinstall from a shell where the CLI is not on PATH drops a
    # tool this repository installed before.
    mkdir -p "$H/.codex" && echo '{}' > "$H/.codex/.install-manifest.json"
    [ "$(HOME="$H" PATH="$WORK/claude-bin:$WORK/sys" detect_install_tools)" = "claude,codex" ] && echo ok7
    # Defect: the legacy names stop working, or win over --tools.
    resolve_install_tools "" "y" "" && [ "$INSTALL_TOOLS" = "claude,codex" ] && echo ok8
    resolve_install_tools "" "only" "" && [ "$INSTALL_TOOLS" = "codex" ] && echo ok9
    resolve_install_tools "claude" "only" "" && [ "$INSTALL_TOOLS" = "claude" ] && echo ok10
    # Defect: --type on a machine where only Codex is found installs no Claude
    # Code, although the install type is a Claude Code choice.
    HOME="$WORK" PATH="$WORK/codex-bin:$WORK/sys" resolve_install_tools "" "" "1" \
        && [ "$INSTALL_TOOLS" = "claude,codex" ] && [ "$INSTALL_TOOLS_SOURCE" = detected ] && echo ok11
) > "$WORK/unit" 2>&1
UNIT_LABELS=(
    "a list in any order and case comes out claude,codex, each once"
    "an unknown tool is refused"
    "an empty list is refused"
    "nothing found: claude"
    "only codex on PATH: codex"
    "both on PATH: claude,codex"
    "a tool installed before counts as found"
    "INSTALL_CODEX=y is claude,codex"
    "INSTALL_CODEX=only is codex"
    "--tools wins over INSTALL_CODEX"
    "an install type adds claude to a detected codex"
)
for i in "${!UNIT_LABELS[@]}"; do
    check "${UNIT_LABELS[$i]}" "grep -qx 'ok$((i + 1))' '$WORK/unit'"
done

echo ""
echo "=== --tools claude on a clean HOME (acceptance 1) ==="
HA="$(new_home claude)"
run_install "$HA" --tools claude --type 1 --yes
# Defect: a Claude Code install with the new selection fails or is not what
# verify expects.
check "--tools claude installs (exit 0)" "[ '$RC' = 0 ]" || show_out
check "--tools claude writes no ~/.codex" "[ ! -e '$HA/.codex' ]"
check "--tools claude writes the shared tree" "[ -f '$HA/.agents/instructions.md' ] && [ -d '$HA/.agents/skills/ci-fix' ]"
run_verify "$HA"
check "verify passes the install" "[ '$VRC' = 0 ]"
# Defect: verify does not report the shared tree and the adapter apart.
check "verify reports the shared tree and Claude Code on their own lines" \
    "grep -q 'Shared tree (~/.agents): [0-9]* checks, in sync: [0-9]*, different: 0, missing: 0' '$OUT' && grep -q 'Claude Code (~/.claude): [0-9]* checks, in sync: [0-9]*, different: 0, missing: 0' '$OUT'"
check "verify of a Claude-only install has no Codex line" "! grep -q 'Codex CLI (' '$OUT'"

echo ""
echo "=== --tools claude,codex writes nothing more outside ~/.codex and ~/.agents (acceptance 2) ==="
HB="$(new_home both)"
run_install "$HB" --tools claude,codex --type 1 --yes
check "--tools claude,codex installs (exit 0)" "[ '$RC' = 0 ]" || show_out
# Defect: the Codex adapter writes into ~/.claude or anywhere else a Claude-only
# install does not, or changes a byte of what it writes.
check "outside ~/.codex and ~/.agents the file list and contents equal a Claude-only install" \
    "[ \"\$(digest '$HA' .agents .codex)\" = \"\$(digest '$HB' .agents .codex)\" ]"
# Defect: the shared tree differs with the tools chosen (installed twice, or
# by an adapter).
check "~/.agents is the same for both selections" "[ \"\$(digest '$HA/.agents')\" = \"\$(digest '$HB/.agents')\" ]"
check "the Codex agent roles are installed" \
    "diff -r '$REPO_ROOT/adapters/codex/agents' '$HB/.codex/agents' > /dev/null"
run_verify "$HB"
check "verify finds both tools and passes" \
    "[ '$VRC' = 0 ] && grep -q 'Tools: claude,codex' '$OUT' && grep -q 'Codex CLI (.*): [0-9]* checks, in sync: [0-9]*, different: 0, missing: 0' '$OUT'"
# Defect: verify misses a changed agent role.
printf '# edit\n' >> "$HB/.codex/agents/analyst.toml"
run_verify "$HB" --tools codex
check "verify --tools codex fails on a changed agent role, under the Codex line" \
    "[ '$VRC' = 1 ] && grep -q 'DIFF: codex agents/analyst.toml' '$OUT' && grep -q 'Codex CLI (.*): .* different: 1' '$OUT' && ! grep -q 'Claude Code (' '$OUT'"

echo ""
echo "=== Edited files under ~/.agents (acceptance 3) ==="
rule="$(cd "$HA/.agents" && find rules -name '*.md' | LC_ALL=C sort | head -1)"
printf '\nmy note\n' >> "$HA/.agents/$rule"
cp "$HA/.agents/$rule" "$WORK/edited-rule"
printf 'mine\n' > "$HA/.agents/skills/my-own.md"
run_install "$HA" --tools claude --type 1 --yes
# Defect: a reinstall overwrites a file the user edited, or keeps it silently.
check "a reinstall keeps the edited file" "cmp -s '$WORK/edited-rule' '$HA/.agents/$rule'"
check "the reinstall reports it by name" \
    "grep -q 'kept 1 locally edited file' '$OUT' && grep -qF '~/.agents/$rule' '$OUT'"
check "a file the installer never wrote stays" "[ \"\$(cat '$HA/.agents/skills/my-own.md')\" = mine ]"
# Defect: verify passes an edited shared file.
run_verify "$HA"
check "verify reports the edited file as a difference of the shared tree" \
    "[ '$VRC' = 1 ] && grep -qF 'DIFF: ~/.agents/$rule' '$OUT' && grep -q 'Shared tree (~/.agents): .* different: 1' '$OUT'"
cp "$REPO_ROOT/core/$rule" "$HA/.agents/$rule"

# Defect: installing one tool prunes or re-renders the shared files another
# tool's install wrote: the manifest of ~/.agents covers all its keys, and a
# Codex-only run must not render ~/.agents/instructions.md for another policy
# than the Claude Code install recorded.
HC="$(new_home policy)"
LANG_ENV="CONTENT_LANGUAGE=exclusive_bilingual"
run_install "$HC" --tools claude --type 1 --yes
digest "$HC/.agents" > "$WORK/agents-before"
LANG_ENV=""
run_install "$HC" --tools codex
check "a Codex-only run after a Claude Code install exits 0" "[ '$RC' = 0 ]" || show_out
check "it leaves ~/.agents byte for byte (no prune, no other policy)" "digest '$HC/.agents' | cmp -s - '$WORK/agents-before'"
check "~/.codex/AGENTS.md is rendered for the recorded policy" "cmp -s '$HC/.agents/instructions.md' '$HC/.codex/AGENTS.md'"
LANG_ENV="CONTENT_LANGUAGE=english"

echo ""
echo "=== Uninstall one tool (acceptance 4) ==="
HD="$(new_home uninstall-codex)"
run_install "$HD" --tools claude,codex --type 1 --yes
digest "$HD/.agents" > "$WORK/agents-d"
digest "$HD/.claude" > "$WORK/claude-d"
printf '# mine\n' >> "$HD/.codex/agents/analyst.toml"
printf 'model = "keep"\n' > "$HD/.codex/config.toml"
run_install "$HD" --uninstall codex
check "--uninstall codex exits 0" "[ '$RC' = 0 ]" || show_out
# Defect: the uninstall leaves the adapter's files, or deletes a file the user
# edited or one it never wrote.
check "the Codex adapter's files are gone" \
    "[ ! -e '$HD/.codex/hooks' ] && [ ! -e '$HD/.codex/hooks.json' ] && [ ! -e '$HD/.codex/AGENTS.md' ] && [ ! -e '$HD/.codex/agents/code-reviewer.toml' ]"
check "an edited Codex file is kept and reported" \
    "grep -q '# mine' '$HD/.codex/agents/analyst.toml' && grep -q 'Kept (edited since the install): agents/analyst.toml' '$OUT'"
check "config.toml is kept" "[ \"\$(cat '$HD/.codex/config.toml')\" = 'model = \"keep\"' ]"
# Defect: removing one tool removes the shared tree or the other tool.
check "~/.agents is untouched" "digest '$HD/.agents' | cmp -s - '$WORK/agents-d'"
check "~/.claude is untouched" "digest '$HD/.claude' | cmp -s - '$WORK/claude-d'"
run_verify "$HD" --tools claude
check "verify --tools claude still passes" "[ '$VRC' = 0 ]"

HE="$(new_home uninstall-claude)"
run_install "$HE" --tools claude,codex --type 1 --yes
digest "$HE/.agents" > "$WORK/agents-e"
digest "$HE/.codex" > "$WORK/codex-e"
printf 'my own\n' > "$HE/.claude/history.jsonl"
run_install "$HE" --uninstall claude
check "--uninstall claude exits 0" "[ '$RC' = 0 ]" || show_out
check "the Claude Code adapter's files are gone" \
    "[ ! -e '$HE/.claude/CLAUDE.md' ] && [ ! -e '$HE/.claude/hooks' ] && [ ! -e '$HE/.claude/skills' ] && [ ! -e '$HE/.claude/.install-manifest.json' ]"
# Defect: settings.json stays and registers hooks that no longer exist, or
# the user's own keys in it are lost.
check "settings.json is moved aside, not deleted" \
    "[ ! -e '$HE/.claude/settings.json' ] && [ -f '$HE/.claude/settings.json.uninstalled' ]"
check "a file of the user's in ~/.claude stays" "[ \"\$(cat '$HE/.claude/history.jsonl')\" = 'my own' ]"
check "~/.agents is untouched" "digest '$HE/.agents' | cmp -s - '$WORK/agents-e'"
check "~/.codex is untouched" "digest '$HE/.codex' | cmp -s - '$WORK/codex-e'"
run_verify "$HE"
check "verify (tools found: codex) still passes" "[ '$VRC' = 0 ] && grep -q 'Tools: codex' '$OUT'"
# Defect: an unknown tool name removes something.
run_install "$HE" --uninstall gemini
check "--uninstall of an unknown tool fails and removes nothing" \
    "[ '$RC' != 0 ] && digest '$HE/.codex' | cmp -s - '$WORK/codex-e'"

echo ""
echo "=== Default selection ==="
# Defect: without --tools the installer ignores the tools found, or a Codex-only
# machine gets a Claude Code install it did not ask for.
HF="$(new_home found-codex)"
TPATH="$WORK/codex-bin:$WORK/sys"
run_install "$HF" --yes
check "only Codex found: the shared tree and the Codex adapter, no ~/.claude" \
    "[ '$RC' = 0 ] && [ -f '$HF/.codex/hooks.json' ] && [ -f '$HF/.agents/instructions.md' ] && [ ! -e '$HF/.claude' ] && grep -q 'Tools: codex (found on this machine' '$OUT'"
HG="$(new_home found-both)"
TPATH="$WORK/claude-bin:$WORK/codex-bin:$WORK/sys"
run_install "$HG" --type 1 --yes
check "both found: both installed" "[ '$RC' = 0 ] && [ -f '$HG/.codex/hooks.json' ] && [ -f '$HG/.claude/CLAUDE.md' ]"
# Defect: install.sh ignores INSTALL_TOOLS, so an unattended install that
# names its tools gets the detected ones instead.
HJ="$(new_home env-tools)"
LANG_ENV="CONTENT_LANGUAGE=english INSTALL_TOOLS=claude" run_install "$HJ" --type 1 --yes
check "INSTALL_TOOLS=claude wins over a Codex found on the machine" \
    "[ '$RC' = 0 ] && [ -f '$HJ/.claude/CLAUDE.md' ] && [ ! -e '$HJ/.codex' ]"
# Defect: a Codex found on a machine without jq makes an unattended install
# fail that worked before, or an explicit Codex install without jq writes a
# half install.
HH="$(new_home nojq)"
TPATH="$WORK/claude-bin:$WORK/codex-bin:$WORK/sys-nojq"
run_install "$HH" --type 1 --yes
check "Codex found without jq: Claude Code installs, Codex is skipped with a warning" \
    "[ '$RC' = 0 ] && [ -f '$HH/.claude/CLAUDE.md' ] && [ ! -e '$HH/.codex' ] && grep -q 'jq is missing' '$OUT'"
HI="$(new_home nojq-explicit)"
run_install "$HI" --tools codex
check "--tools codex without jq fails before writing anything" \
    "[ '$RC' != 0 ] && [ -z \"\$(ls -A '$HI' | grep -v '^Library$')\" ]"
TPATH="$WORK/claude-bin:$WORK/sys"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
