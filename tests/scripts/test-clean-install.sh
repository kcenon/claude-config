#!/bin/bash
# test-clean-install.sh
# scripts/clean-install.sh (#1112) in temporary HOMEs: what the installer wrote
# for each tool and in ~/.agents is backed up and removed, edited or not, the
# installer runs again, and nothing outside the installer's paths changes.
#
# Every run sets HOME to a directory under TMPDIR and unsets CODEX_HOME, so the
# real ~/.claude, ~/.codex and ~/.agents are never read or written. PATH is a
# copy of the caller's PATH without claude and codex, plus fake commands, as
# in test-install-tools.sh.
#
# Each case names the defect it catches.
#
# Run: bash tests/scripts/test-clean-install.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0
SKIP=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; return 1; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/clean-install.XXXXXX")"
trap 'chmod -R u+rwX "$WORK" 2> /dev/null; rm -rf "$WORK"' EXIT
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

mkdir -p "$WORK/claude-bin" "$WORK/codex-bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/claude-bin/claude"
printf '#!/bin/sh\necho "codex test"\n' > "$WORK/codex-bin/codex"
chmod +x "$WORK/claude-bin/claude" "$WORK/codex-bin/codex"

new_home() {
    local h="$WORK/$1 home"
    mkdir -p "$h"
    printf '%s\n' "$h"
}

TPATH="$WORK/claude-bin:$WORK/codex-bin:$WORK/sys"

# The environment of every run: a scratch HOME, no CODEX_HOME, no inherited
# tool or install selection.
run_in() {
    local h="$1"
    shift
    env -u CODEX_HOME -u INSTALL_TOOLS -u INSTALL_CODEX -u UNINSTALL_TOOL -u INSTALL_TYPE \
        -u INSTALL_GUARD_ASK_MODE -u CLAUDE_MEMORY_REPO_URL -u MANIFEST_PATH -u BOOTSTRAP_FORCE \
        HOME="$h" USERPROFILE="$h" PATH="$TPATH" CONTENT_LANGUAGE=english \
        AGENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n "$@"
}

# run_install <home> <args...>: sets RC.
run_install() {
    local h="$1"
    shift
    RC=0
    run_in "$h" bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1 || RC=$?
}

# run_clean <home> <args...>: sets RC. stdin is not a terminal.
run_clean() {
    local h="$1"
    shift
    RC=0
    (cd "$WORK" && run_in "$h" bash "$REPO_ROOT/scripts/clean-install.sh" "$@") < /dev/null > "$OUT" 2>&1 || RC=$?
}

if command -v sha256sum > /dev/null 2>&1; then HASH=(sha256sum); else HASH=(shasum -a 256); fi

# digest <dir>: every file below <dir> with its hash, sorted. Library/Caches is
# where macOS python keeps its own cache.
digest() {
    (cd "$1" && find . -path ./Library/Caches -prune -o -type f -print | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s %s\n' "$("${HASH[@]}" "$f" | cut -d' ' -f1)" "$f"
    done)
}

show_out() { sed 's/^/    /' "$OUT" | tail -30; }

# set_json_key <file> <key> <string value>
set_json_key() {
    local tmp="$WORK/json.tmp"
    jq --arg k "$2" --arg v "$3" '.[$k] = $v' "$1" > "$tmp" && mv "$tmp" "$1"
}

echo "=== Options are checked before anything is changed ==="
HU="$(new_home usage)"
run_clean "$HU" --yes --no-such-option
# Defect: an option install.sh would reject is passed on and fails the run
# after the removal.
check "an unknown option exits 2 and writes nothing" "[ '$RC' = 2 ] && [ -z \"\$(ls -A '$HU')\" ]"
run_clean "$HU" --yes --uninstall codex
check "--uninstall is refused (it does not install again)" "[ '$RC' = 2 ] && [ -z \"\$(ls -A '$HU')\" ]"

echo ""
echo "=== Claude Code and Codex, with drift (both tools) ==="
HB="$(new_home both)"
mkdir -p "$HB/.codex"
printf 'model = "mine"\n' > "$HB/.codex/config.toml"
run_install "$HB" --tools claude,codex --type 1 --yes
check "setup: install of both tools over a config.toml of the user's" \
    "[ '$RC' = 0 ] && [ -f '$HB/.codex/config.toml.claude-config' ]" || show_out
# A tracked file edited since the install, in ~/.claude and in ~/.agents.
printf '\nmy edit\n' >> "$HB/.claude/CLAUDE.md"
printf '\nmy edit\n' >> "$HB/.agents/instructions.md"
# A file of the user's at a path the installer writes, not tracked (an install
# from before the manifest).
printf 'my own commit settings\n' > "$HB/.claude/commit-settings.md"
python3 - "$HB/.claude/.install-manifest.json" << 'PY'
import json, sys
p = sys.argv[1]
m = json.load(open(p))
del m["files"]["commit-settings.md"]
json.dump(m, open(p, "w"), indent=2)
PY
# Files the installer writes outside a manifest.
printf '{"old": true}\n' > "$HB/.claude/settings.json.uninstalled"
printf '{"older": true}\n' > "$HB/.claude/settings.json.uninstalled.20260101000000"
set_json_key "$HB/.claude/settings.json" model opus-test
cp "$HB/.claude/settings.json" "$WORK/settings-before"
# Files outside the installer's paths: sign-in, session, a skill and a hook of
# the user's, Codex sign-in and session, a shared skill of the user's.
mkdir -p "$HB/.claude/projects/p" "$HB/.claude/skills/my-skill" "$HB/.codex/sessions" "$HB/.agents/skills/mine"
printf '{"signin": 1}\n' > "$HB/.claude.json"
printf '{"turn": 1}\n' > "$HB/.claude/projects/p/session.jsonl"
printf -- '---\nname: my-skill\n---\n' > "$HB/.claude/skills/my-skill/SKILL.md"
printf '#!/bin/sh\n' > "$HB/.claude/hooks/my-hook.sh"
printf '{"token": "x"}\n' > "$HB/.codex/auth.json"
printf '{"turn": 1}\n' > "$HB/.codex/sessions/s.jsonl"
printf -- '---\nname: mine\n---\n' > "$HB/.agents/skills/mine/SKILL.md"
USER_FILES=".claude.json .claude/projects/p/session.jsonl .claude/skills/my-skill/SKILL.md .claude/hooks/my-hook.sh .codex/auth.json .codex/sessions/s.jsonl .agents/skills/mine/SKILL.md"
mkdir -p "$WORK/user-files"
for f in $USER_FILES; do
    mkdir -p "$WORK/user-files/$(dirname "$f")"
    cp -p "$HB/$f" "$WORK/user-files/$f"
done
digest "$HB" > "$WORK/home-before"

run_clean "$HB" --dry-run --tools claude,codex --type 1
# Defect: --dry-run removes, backs up or installs something.
check "--dry-run exits 0 and lists the edited file" \
    "[ '$RC' = 0 ] && grep -qF '$HB/.claude/CLAUDE.md' '$OUT' && grep -q 'Dry run: nothing was changed' '$OUT'" || show_out
check "--dry-run changes no file of the home" "digest '$HB' | cmp -s - '$WORK/home-before'"
# Defect: the list is built from a directory wildcard, so a file of the user's
# is listed for removal.
check "the list names no file of the user's" \
    "! grep -qF -e '.claude/projects/' -e 'my-skill' -e 'my-hook.sh' -e 'auth.json' -e 'sessions/' -e '.agents/skills/mine' '$OUT'"

run_clean "$HB" --tools claude,codex --type 1
# Defect: without --yes and without a terminal the run goes on, or stops
# without saying why.
check "without --yes and without a terminal it stops and says why" \
    "[ '$RC' = 1 ] && grep -q 'no terminal to ask on and --yes was not given; nothing was changed' '$OUT'" || show_out
check "... and changes no file of the home" "digest '$HB' | cmp -s - '$WORK/home-before'"

if [ "$(id -u)" = 0 ]; then
    SKIP=$((SKIP + 1))
    echo "  SKIP: a failed backup (root reads a file of mode 000)"
else
    # ~/.agents is the last target, so a copy that fails there comes after the
    # copies of every Claude Code and Codex file.
    chmod 000 "$HB/.agents/instructions.md"
    run_clean "$HB" --yes --tools claude,codex --type 1 --backup-dir "$WORK/backup-fail"
    chmod 644 "$HB/.agents/instructions.md"
    # Defect: a file is removed before every backup has succeeded.
    check "a failed backup stops the run before the first removal" \
        "[ '$RC' = 1 ] && grep -q 'nothing was removed' '$OUT' && [ -f '$WORK/backup-fail/claude/CLAUDE.md' ]" || show_out
    check "... and changes no file of the home" "digest '$HB' | cmp -s - '$WORK/home-before'"
fi

run_clean "$HB" --yes --tools claude,codex --type 1
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
BK="$(find "$HB/.agents/backups" -mindepth 1 -maxdepth 1 -type d -name 'clean-install-*' 2> /dev/null | head -1)"
check "the backup is in ~/.agents/backups/clean-install-<timestamp>/" "[ -n '$BK' ] && [ -d '$BK/claude' ] && [ -d '$BK/codex' ] && [ -d '$BK/agents' ]"
# Defect: an edited tracked file, or a file of the user's at an installer
# path, survives the clean install (a reinstall keeps both).
check "the edited tracked files hold the installer's version" \
    "cmp -s '$HB/.claude/CLAUDE.md' '$REPO_ROOT/global/CLAUDE.md' && ! grep -q 'my edit' '$HB/.agents/instructions.md'"
check "the untracked file at an installer path holds the installer's version" \
    "cmp -s '$HB/.claude/commit-settings.md' '$REPO_ROOT/global/commit-settings.md'"
check "config.toml is the template and no side file is left" \
    "cmp -s '$HB/.codex/config.toml' '$REPO_ROOT/adapters/codex/config/config.posix.toml' && [ ! -e '$HB/.codex/config.toml.claude-config' ] && [ ! -e '$HB/.codex/hooks.json.claude-config' ]"
check "settings.json.uninstalled and its dated copy are removed" \
    "[ ! -e '$HB/.claude/settings.json.uninstalled' ] && [ ! -e '$HB/.claude/settings.json.uninstalled.20260101000000' ]"
# Defect: a removed file is not in the backup, or not under its own path.
check "each previous file is in the backup under its path" \
    "grep -q 'my edit' '$BK/claude/CLAUDE.md' && grep -q 'my edit' '$BK/agents/instructions.md' && grep -q 'my own commit settings' '$BK/claude/commit-settings.md' && grep -q 'mine' '$BK/codex/config.toml' && [ -f '$BK/codex/config.toml.claude-config' ] && [ -f '$BK/claude/settings.json.uninstalled.20260101000000' ] && [ -f '$BK/claude/.install-manifest.json' ]"
check "settings.json is in the backup as it was" "cmp -s '$BK/claude/settings.json' '$WORK/settings-before'"
# Defect: the user's own settings keys are lost without --reset-settings.
check "without --reset-settings the user's own key is carried over" \
    "[ \"\$(jq -r .model '$HB/.claude/settings.json')\" = opus-test ]"
# Defect: a file outside the installer's paths is changed or removed.
same=1
for f in $USER_FILES; do cmp -s "$HB/$f" "$WORK/user-files/$f" || same=0; done
check "every file outside the installer's paths is byte-identical" "[ '$same' = 1 ]"

echo ""
echo "=== Claude Code only, with --reset-settings ==="
TPATH="$WORK/claude-bin:$WORK/sys"
HA="$(new_home claude)"
run_install "$HA" --tools claude --type 1 --yes
set_json_key "$HA/.claude/settings.json" model opus-test
run_clean "$HA" --yes --tools claude --type 1 --reset-settings --backup-dir "$WORK/backup-claude"
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
check "no Codex home is written" "[ ! -e '$HA/.codex' ]"
# Defect: --reset-settings keeps the user's keys, or loses them without a
# backup.
check "--reset-settings drops the user's own key" "[ \"\$(jq -r '.model // \"none\"' '$HA/.claude/settings.json')\" = none ]"
check "... which stays in the backup" "[ \"\$(jq -r .model '$WORK/backup-claude/claude/settings.json')\" = opus-test ]"
check "--backup-dir is used instead of ~/.agents/backups" "[ ! -e '$HA/.agents/backups' ] && [ -f '$WORK/backup-claude/agents/instructions.md' ]"

echo ""
echo "=== Codex CLI only ==="
TPATH="$WORK/codex-bin:$WORK/sys"
HC="$(new_home codex)"
run_install "$HC" --tools codex
printf '\n[hooks.state."x:pre_tool_use:0:0"]\ntrusted_hash = "abc"\n' >> "$HC/.codex/config.toml"
run_clean "$HC" --yes --tools codex
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
check "no ~/.claude is written" "[ ! -e '$HC/.claude' ]"
# Defect: config.toml with a trust record is kept, as a reinstall keeps it.
check "config.toml is the template again, the old one in the backup" \
    "cmp -s '$HC/.codex/config.toml' '$REPO_ROOT/adapters/codex/config/config.posix.toml' && grep -q trusted_hash \"\$(find '$HC/.agents/backups' -path '*/codex/config.toml')\""
check "the run says the hook must be trusted again" "grep -q 'trust the hook again' '$OUT'"

echo ""
echo "=== Both installed, --tools codex ==="
TPATH="$WORK/claude-bin:$WORK/codex-bin:$WORK/sys"
HD="$(new_home drop-claude)"
run_install "$HD" --tools claude,codex --type 1 --yes
cp "$HD/.claude/settings.json" "$WORK/settings-drop"
run_clean "$HD" --yes --tools codex --backup-dir "$WORK/backup-drop"
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
# Defect: Claude Code is removed and not installed again, but settings.json
# stays and registers the hooks just removed.
check "~/.claude/settings.json is removed, the list says why" \
    "[ ! -e '$HD/.claude/settings.json' ] && grep -q 'Claude Code is not installed again, and it registers the hooks' '$OUT'"
check "... and is in the backup as it was" "cmp -s '$WORK/backup-drop/claude/settings.json' '$WORK/settings-drop'"
check "the Claude Code install files are gone" \
    "[ ! -e '$HD/.claude/CLAUDE.md' ] && [ ! -e '$HD/.claude/hooks' ] && [ ! -e '$HD/.claude/.install-manifest.json' ]"
check "Codex is installed again" "[ -f '$HD/.codex/.install-manifest.json' ] && [ -f '$HD/.codex/hooks.json' ]"

echo ""
echo "=== Codex settings of the user's, never installed here, --tools claude ==="
HF="$(new_home codex-own)"
mkdir -p "$HF/.codex/rules" "$HF/.codex/agents"
printf 'model = "mine"\n' > "$HF/.codex/config.toml"
printf '# my Codex rules\n' > "$HF/.codex/AGENTS.md"
printf 'prefix_rule(pattern = ["ls"], decision = "allow")\n' > "$HF/.codex/rules/default.rules"
printf 'name = "code-reviewer"\n' > "$HF/.codex/agents/code-reviewer.toml"
digest "$HF/.codex" > "$WORK/codex-own-before"
run_clean "$HF" --yes --tools claude --type 1
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
# Defect (#1120): a file of the tool's own at an installer path counts the
# tool as installed, so files this repository never wrote are removed and
# nothing is installed in their place.
check "Codex, never installed here, is reported as left alone" \
    "grep -q 'Codex CLI .* installed: no  -> nothing installed, left alone' '$OUT' && ! grep -q 'WARNING: Codex CLI' '$OUT'"
check "every file under ~/.codex is byte-identical" "digest '$HF/.codex' | cmp -s - '$WORK/codex-own-before'"
check "nothing of Codex is in the backup" "[ -z \"\$(find '$HF/.agents/backups' -path '*/codex/*' 2> /dev/null)\" ]"

echo ""
echo "=== Codex installed over a config.toml of the user's, --tools claude ==="
HG="$(new_home drop-codex)"
mkdir -p "$HG/.codex"
printf 'model = "mine"\n' > "$HG/.codex/config.toml"
run_install "$HG" --tools claude,codex --type 1 --yes
cp "$HG/.codex/config.toml" "$WORK/config-drop-codex"
run_clean "$HG" --yes --tools claude --type 1 --backup-dir "$WORK/backup-drop-codex"
check "the clean install exits 0 (verify passes)" "[ '$RC' = 0 ]" || show_out
# Defect (#1120): a tool left out of --tools loses the file of the user's that
# the installer kept at its path, and nothing replaces it.
check "the user's config.toml is byte-identical and listed as left in place" \
    "cmp -s '$HG/.codex/config.toml' '$WORK/config-drop-codex' && grep -q 'config.toml (not installed by this repository' '$OUT'"
check "the files this repository installed for Codex are removed, into the backup" \
    "[ ! -e '$HG/.codex/.install-manifest.json' ] && [ ! -e '$HG/.codex/hooks.json' ] && [ ! -e '$HG/.codex/config.toml.claude-config' ] && [ -f '$WORK/backup-drop-codex/codex/config.toml.claude-config' ]"
check "... and the user's config.toml is not in the backup" "[ ! -e '$WORK/backup-drop-codex/codex/config.toml' ]"

echo ""
echo "=== A home with no install ==="
TPATH="$WORK/claude-bin:$WORK/sys"
HE="$(new_home empty)"
run_clean "$HE" --yes --type 1
# Defect: an empty home fails, or ends as anything but a normal install.
check "it ends as a normal install (exit 0, verify passes)" \
    "[ '$RC' = 0 ] && [ -f '$HE/.claude/.install-manifest.json' ] && [ -f '$HE/.agents/.install-manifest.json' ]" || show_out
check "there is nothing to back up, so no backup directory" \
    "[ ! -e '$HE/.agents/backups' ] && grep -q 'nothing to back up' '$OUT'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $SKIP skipped ==="
[ "$FAIL" -eq 0 ]
