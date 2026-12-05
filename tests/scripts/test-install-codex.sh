#!/bin/bash
# test-install-codex.sh
# The Codex CLI target of scripts/install.sh and scripts/verify.sh (#1078),
# in a temporary HOME: what it installs and registers, what it leaves alone
# (~/.claude, config.toml, a hooks.json it did not write), what verify
# reports, and that a Claude-only install is the same with the target present
# in the repository.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-install-codex.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ASK_NOTE="the user has to run it in their own terminal"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-codex.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# A HOME with a space: the registered command must keep the path one word.
new_home() {
    local h="$WORK/$1 home"
    mkdir -p "$h"
    printf '%s\n' "$h"
}

# mirror_path <dir>: links every command on PATH except claude and codex into
# <dir>. Since #1083 an install without a tool selection installs the tools
# found on the machine, so the runs below must not find a real codex.
mirror_path() {
    local dir="$1" p f n
    mkdir -p "$dir"
    local IFS=:
    for p in $PATH; do
        [ -d "$p" ] || continue
        for f in "$p"/*; do
            n="${f##*/}"
            case "$n" in claude | codex) continue ;; esac
            [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n"
        done
    done
}
mirror_path "$WORK/sys"

# run_install <home> <args...>
run_install() {
    local h="$1"
    shift
    env -u CODEX_HOME -u INSTALL_TOOLS HOME="$h" USERPROFILE="$h" PATH="$WORK/bin:$WORK/sys" \
        AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1
}

# run_verify <home> <args...>: sets VRC.
run_verify() {
    local h="$1"
    shift
    VRC=0
    env -u CODEX_HOME HOME="$h" bash "$REPO_ROOT/scripts/verify.sh" "$@" > "$OUT" 2>&1 || VRC=$?
}

# tree_digest <dir>: every file below <dir> with its hash, sorted.
tree_digest() {
    (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 2> /dev/null \
        || find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum)
}

mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/npm"
chmod +x "$WORK/bin/claude" "$WORK/bin/npm"

echo "=== install.sh --codex-only ==="
H="$(new_home only)"
mkdir -p "$H/.codex"
printf 'model = "keep-me"\n' > "$H/.codex/config.toml"
cp "$H/.codex/config.toml" "$WORK/config.before"

# Defect: the Codex target fails to install, or touches ~/.claude.
if run_install "$H" --codex-only; then pass "codex-only install exits 0"; else fail "codex-only install exits 0"; sed 's/^/    /' "$OUT"; fi
check "codex-only install creates nothing under ~/.claude" "[ ! -e '$H/.claude' ]"
check "entry, guards and libraries are installed" \
    "[ -x '$H/.codex/hooks/pre-tool-use.sh' ] && [ -f '$H/.codex/hooks/guards/dangerous-command-guard.sh' ] && [ -f '$H/.codex/hooks/lib/tokenize-shell.sh' ]"
# Defect: the installer writes the user's config.toml.
check "config.toml is left byte for byte" "cmp -s '$WORK/config.before' '$H/.codex/config.toml'"
# Defect: the install notes leave out the trust step, so the guards sit
# untrusted and codex exec skips them without a message.
check "install output names the /hooks trust step" "grep -q 'open /hooks' '$OUT'"

# Defect: the registered command does not start the installed entry (a path
# with a space split in two), so Codex runs a command that fails, not a guard.
cmd="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$H/.codex/hooks.json")"
RC=0
jq -nc --arg d "$REPO_ROOT" '{tool_name: "Bash", tool_input: {command: "git clean -fd"}, cwd: $d}' \
    | sh -c "$cmd" > /dev/null 2> "$WORK/err" || RC=$?
check "the registered command runs the entry, which blocks an ask with the note" \
    "[ '$RC' = 2 ] && grep -q '$ASK_NOTE' '$WORK/err'"
check "the registration is a PreToolUse group with the Bash matcher" \
    "[ \"\$(jq -r '.hooks.PreToolUse[0].matcher' '$H/.codex/hooks.json')\" = Bash ]"

# Defect: verify fails a fresh install for want of trust (CI cannot trust), or
# says nothing about it.
run_verify "$H" --codex-only
check "verify --codex-only passes a fresh install" "[ '$VRC' = 0 ]"
check "verify reports that no trust record exists" "grep -q 'TRUST: no Codex trust record' '$OUT'"

# Defect: verify claims there is no trust record when config.toml holds one.
printf '[hooks.state."%s/.codex/hooks.json:pre_tool_use:0:0"]\ntrusted_hash = "x"\n' "$H" >> "$H/.codex/config.toml"
run_verify "$H" --codex-only
check "verify does not claim 'no record' when a trust record exists" \
    "[ '$VRC' = 0 ] && grep -q 'TRUST: not checked' '$OUT' && ! grep -q 'no Codex trust record' '$OUT'"
cp "$WORK/config.before" "$H/.codex/config.toml"

# Defect: verify passes when an installed guard differs from the repository.
printf '# local edit\n' >> "$H/.codex/hooks/guards/merge-gate-guard.sh"
run_verify "$H" --codex-only
check "verify fails on a changed guard and names it" "[ '$VRC' = 1 ] && grep -q 'DIFF: codex hooks/guards/merge-gate-guard.sh' '$OUT'"

echo ""
echo "=== AGENTS.md (shared instructions, #1079) ==="
# shellcheck disable=SC1091
. "$REPO_ROOT/scripts/lib/install-prompts.sh"
CONTENT_LANGUAGE=english render_policy_tmpl "$REPO_ROOT/core/instructions/global.md.tmpl" "$WORK/agents-english.md"
# Defect: Codex gets no global instructions; it reads no import and no file
# outside its home (X7), so the text has to be copied there.
check "codex-only install writes ~/.codex/AGENTS.md, the shared text for the policy" \
    "cmp -s '$WORK/agents-english.md' '$H/.codex/AGENTS.md'"
# Since #1083 a Codex-only install builds on the shared tree, as every tool
# selection does ("install the shared tree once and each chosen tool's adapter
# on top of it"); before, it wrote nothing under ~/.agents.
# Defect: Codex gets no shared skills or rules on a machine without Claude Code.
check "codex-only install writes the shared tree to ~/.agents" \
    "cmp -s '$WORK/agents-english.md' '$H/.agents/instructions.md' && [ -f '$H/.agents/skills/ci-fix/SKILL.md' ] && [ -d '$H/.agents/rules' ]"
# Defect: verify passes while AGENTS.md is not the shared text.
printf 'local note\n' >> "$H/.codex/AGENTS.md"
run_verify "$H" --codex-only
check "verify fails on a changed AGENTS.md and names it" "[ '$VRC' = 1 ] && grep -q 'DIFF: codex AGENTS.md' '$OUT'"
# Defect: a reinstall overwrites an AGENTS.md edited after the install.
cp "$H/.codex/AGENTS.md" "$WORK/edited-agents.md"
run_install "$H" --codex-only
check "an edited AGENTS.md is kept, and the shared text goes beside it" \
    "cmp -s '$WORK/edited-agents.md' '$H/.codex/AGENTS.md' && cmp -s '$WORK/agents-english.md' '$H/.codex/AGENTS.md.claude-config' && grep -q 'Codex AGENTS.md kept' '$OUT'"
run_verify "$H" --codex-only
check "verify fails while the shared text is only beside AGENTS.md" \
    "[ '$VRC' = 1 ] && grep -q 'AGENTS.md.claude-config, which Codex does not read' '$OUT'"
# Defect: verify reports AGENTS.md as different although it is the shared
# text again, so the aside file left beside it misleads the check.
cp "$WORK/agents-english.md" "$H/.codex/AGENTS.md"
run_verify "$H" --codex-only
# (The guard edited above is still different, so only this line is checked.)
check "an AGENTS.md brought back to the shared text is in sync again" "grep -q 'SYNC: codex AGENTS.md' '$OUT'"
# Defect: an AGENTS.md the user wrote before any install is overwritten.
H4="$(new_home own-agents)"
mkdir -p "$H4/.codex"
printf '# My Codex rules\n' > "$H4/.codex/AGENTS.md"
run_install "$H4" --codex-only
check "an AGENTS.md the installer did not write is kept" "[ \"\$(cat '$H4/.codex/AGENTS.md')\" = '# My Codex rules' ]"

echo ""
echo "=== hooks.json ownership ==="

# Defect: a reinstall treats the installer's own unedited hooks.json as the
# user's and stops updating it.
H2="$(new_home upgrade)"
run_install "$H2" --codex-only
printf '{"hooks":{}}\n' > "$H2/.codex/hooks.json"
# Record the stand-in as the installer's last version, as an older release would.
python3 - "$H2/.codex/.install-manifest.json" "$(shasum -a 256 "$H2/.codex/hooks.json" 2> /dev/null | cut -d' ' -f1 || sha256sum "$H2/.codex/hooks.json" | cut -d' ' -f1)" << 'PY'
import json, sys
p, sha = sys.argv[1], sys.argv[2]
m = json.load(open(p))
m["files"]["hooks.json"] = sha
json.dump(m, open(p, "w"), indent=2, sort_keys=True)
PY
run_install "$H2" --codex-only
check "an unedited hooks.json of an earlier install is updated" \
    "grep -q 'hooks.json updated' '$OUT' && jq -e '.hooks.PreToolUse' '$H2/.codex/hooks.json' > /dev/null"
check "the update says to trust the hook again" "grep -q 'trust it again' '$OUT'"

# Defect: the installer overwrites a hooks.json the user wrote.
H3="$(new_home own)"
mkdir -p "$H3/.codex"
printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"my-hook"}]}]}}\n' > "$H3/.codex/hooks.json"
cp "$H3/.codex/hooks.json" "$WORK/user-hooks.json"
run_install "$H3" --codex-only
check "a hooks.json the installer did not write is kept" "cmp -s '$WORK/user-hooks.json' '$H3/.codex/hooks.json'"
check "the registration is written beside it, with merge steps" \
    "[ -f '$H3/.codex/hooks.json.claude-config' ] && grep -q 'To merge it' '$OUT'"
# Defect: verify passes while Codex reads no registration of the guards.
run_verify "$H3" --codex-only
check "verify fails while the registration is only beside hooks.json" \
    "[ '$VRC' = 1 ] && grep -q 'not registered in hooks.json' '$OUT'"

echo ""
echo "=== existing files: none, this installer's, the user's, the user's edit ==="
# The four files of ~/.codex that a user or Codex may also write. Each is
# placed by the same rule (#1078): written when missing, replaced only when it
# is the unedited file of an earlier install, else kept with the new text
# beside it as <name>.claude-config.
OWNED="config.toml rules/default.rules AGENTS.md hooks.json"
# shellcheck disable=SC1091
. "$REPO_ROOT/scripts/lib/codex-target.sh"
# expected <home> <name> <file>: writes what the installer writes for <name>.
expected() {
    case "$2" in
        config.toml) cp "$REPO_ROOT/adapters/codex/config/config.posix.toml" "$3" ;;
        rules/default.rules) cp "$REPO_ROOT/adapters/codex/rules/default.rules" "$3" ;;
        AGENTS.md) cp "$WORK/agents-english.md" "$3" ;;
        hooks.json) codex_target_hooks_json "$1/.codex/hooks/pre-tool-use.sh" > "$3" ;;
    esac
}
HN="$(new_home owned-none)"
run_install "$HN" --codex-only || fail "install into an empty ~/.codex exits 0"
for f in $OWNED; do
    expected "$HN" "$f" "$WORK/want"
    # Defect: a file the target needs is not written on a machine without one.
    check "none: $f is written" "cmp -s '$WORK/want' '$HN/.codex/$f' && [ ! -e '$HN/.codex/$f.claude-config' ]"
done
run_verify "$HN" --codex-only
# Defect: verify does not count the new files, or fails a fresh install.
check "none: verify passes and counts config.toml and the rules" \
    "[ '$VRC' = 0 ] && grep -q 'SYNC: codex config.toml' '$OUT' && grep -q 'SYNC: codex rules/default.rules' '$OUT'"
run_install "$HN" --codex-only || fail "reinstall exits 0"
for f in $OWNED; do
    expected "$HN" "$f" "$WORK/want"
    # Defect: a reinstall takes its own unedited file for the user's and
    # leaves a .claude-config copy beside it.
    check "this installer's: $f stays, nothing beside it" "cmp -s '$WORK/want' '$HN/.codex/$f' && [ ! -e '$HN/.codex/$f.claude-config' ]"
done
HU="$(new_home owned-user)"
mkdir -p "$HU/.codex/rules"
for f in $OWNED; do printf 'user file %s\n' "$f" > "$HU/.codex/$f"; done
run_install "$HU" --codex-only || fail "install over the user's files exits 0"
for f in $OWNED; do
    expected "$HU" "$f" "$WORK/want"
    # Defect: the installer overwrites a file the user wrote before any install.
    check "the user's: $f is kept, the new text is beside it" \
        "[ \"\$(cat '$HU/.codex/$f')\" = 'user file $f' ] && cmp -s '$WORK/want' '$HU/.codex/$f.claude-config'"
done
check "the user's: the output names the kept config.toml and rules" \
    "grep -q 'Codex config.toml kept' '$OUT' && grep -q 'Codex rules/default.rules kept' '$OUT'"
run_verify "$HU" --codex-only
# Defect: verify fails on the user's own config.toml, or passes while Codex
# loads none of the rules.
check "the user's: verify reports config.toml without counting it, and fails on the rules" \
    "[ '$VRC' = 1 ] && grep -q 'INFO: codex config.toml (template) -- config.toml is kept as yours' '$OUT' && grep -q 'default.rules.claude-config, which Codex does not load' '$OUT'"
# The user's edit, the way Codex itself makes one: a trust record in
# config.toml, an allowed command appended to default.rules.
printf '[hooks.state."x:pre_tool_use:0:0"]\ntrusted_hash = "x"\n' >> "$HN/.codex/config.toml"
printf 'prefix_rule(pattern = ["ls"], decision = "allow")\n' >> "$HN/.codex/rules/default.rules"
printf 'local edit\n' >> "$HN/.codex/AGENTS.md"
printf '\n' >> "$HN/.codex/hooks.json"
for f in $OWNED; do cp "$HN/.codex/$f" "$WORK/edited-$(basename "$f")"; done
run_install "$HN" --codex-only || fail "reinstall over edited files exits 0"
for f in $OWNED; do
    expected "$HN" "$f" "$WORK/want"
    # Defect: a reinstall overwrites a file edited after the install.
    check "the user's edit: $f is kept, the new text is beside it" \
        "cmp -s '$WORK/edited-$(basename "$f")' '$HN/.codex/$f' && cmp -s '$WORK/want' '$HN/.codex/$f.claude-config'"
done
# Defect: verify fails once Codex has recorded trust in config.toml or added an
# allowed command to default.rules, although the shipped rules are all there.
# (AGENTS.md and hooks.json were edited too, so only these lines are checked.)
run_verify "$HN" --codex-only
check "the user's edit: verify takes a config.toml with a trust record as not counted" \
    "grep -q 'INFO: codex config.toml (template)' '$OUT' && ! grep -q 'DIFF: codex config.toml' '$OUT'"
check "the user's edit: verify finds the shipped rules in an appended default.rules" "grep -q 'SYNC: codex rules/default.rules' '$OUT'"
# Defect: the uninstall deletes the config.toml Codex recorded trust in, or
# leaves the unedited template and rules behind.
HR="$(new_home owned-remove)"
run_install "$HR" --codex-only || fail "install before the uninstall exits 0"
run_install "$HR" --uninstall codex || fail "--uninstall codex exits 0"
check "uninstall removes the unedited config.toml and rules" "[ ! -e '$HR/.codex/config.toml' ] && [ ! -e '$HR/.codex/rules/default.rules' ]"
check "uninstall keeps the edited config.toml" \
    "run_install '$HN' --uninstall codex && cmp -s '$WORK/edited-config.toml' '$HN/.codex/config.toml'"

echo ""
echo "=== Claude-only install ==="

# Defect: the Codex target is on when Codex is not found on the machine, or
# its presence changes what a Claude-only install writes under ~/.claude.
HA="$(new_home claude-a)"
HB="$(new_home claude-b)"
run_install "$HA" --type 1 --yes || { fail "Claude-only install exits 0"; sed 's/^/    /' "$OUT"; }
check "a Claude-only install creates no ~/.codex" "[ ! -e '$HA/.codex' ]"
run_verify "$HA"
check "verify without --codex has no Codex section" "! grep -qE 'Codex CLI target|codex hooks' '$OUT'"
run_install "$HB" --type 1 --yes --codex || { fail "Claude + Codex install exits 0"; sed 's/^/    /' "$OUT"; }
check "--codex adds the Codex target" "[ -f '$HB/.codex/hooks.json' ]"
check "--codex leaves the ~/.claude tree byte for byte as a Claude-only install" \
    "[ \"\$(tree_digest '$HA/.claude')\" = \"\$(tree_digest '$HB/.claude')\" ]"
run_verify "$HB" --codex
check "verify --codex counts the Codex checks into the sync summary" "grep -q 'SYNC: codex hooks.json' '$OUT'"
# Defect (#1080): with the Codex target, Codex finds none of the shared skills
# where it reads them (X1), gets one that directs Claude Code features, or
# gets a skill Claude Code runs only on request without the policy that keeps
# Codex from starting it by itself.
check "with --codex, ~/.agents/skills/ holds the global shared skills" \
    "[ -f '$HB/.agents/skills/ci-fix/SKILL.md' ] && diff -r '$REPO_ROOT/core/skills/ci-fix' '$HB/.agents/skills/ci-fix' > /dev/null"
check "with --codex, ~/.agents/skills/ holds no Claude-only or project skill" \
    "[ ! -e '$HB/.agents/skills/harness' ] && [ ! -e '$HB/.agents/skills/git-status' ]"
# Defect (#1102): the Claude Code part of a split skill (team mode, restart,
# sandbox note) reaches the Codex copy, or the shared files of it do not.
check "with --codex, a split skill reaches ~/.agents/skills/ without its Claude Code part" \
    "diff -r '$REPO_ROOT/core/skills/pr-work' '$HB/.agents/skills/pr-work' > /dev/null"
check "with --codex, a hidden shared skill has allow_implicit_invocation: false" \
    "grep -qx '  allow_implicit_invocation: false' '$HB/.agents/skills/ci-fix/agents/openai.yaml'"
# Defect: the Codex copy and the file Claude Code imports are rendered for
# different policies in one install.
HC="$(new_home claude-c)"
env -u CODEX_HOME -u INSTALL_TOOLS HOME="$HC" USERPROFILE="$HC" PATH="$WORK/bin:$WORK/sys" \
    AGENT_LANGUAGE=korean CONTENT_LANGUAGE=exclusive_bilingual INSTALL_NPM=n CREATE_LOCAL=n \
    bash "$REPO_ROOT/scripts/install.sh" --type 1 --yes --codex < /dev/null > "$OUT" 2>&1 || fail "Claude + Codex install (exclusive_bilingual) exits 0"
check "with --codex, ~/.codex/AGENTS.md equals ~/.agents/instructions.md for a non-default policy" \
    "cmp -s '$HC/.agents/instructions.md' '$HC/.codex/AGENTS.md' && grep -q 'document-exclusive' '$HC/.codex/AGENTS.md'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
