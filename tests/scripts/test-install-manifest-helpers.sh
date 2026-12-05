#!/bin/bash
# test-install-manifest-helpers.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/install-manifest.sh"

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/manifest-helpers.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

export MANIFEST_PATH="$TEST_DIR/.claude/.install-manifest.json"

export HOME="$TEST_DIR"
mkdir -p "$HOME/.claude"

# Mock guarded_copy to write to manifest directly without prompt
export BOOTSTRAP_FORCE=1

# Test update_claude_settings_json
echo '{"test": 1}' > "$TEST_DIR/settings.json"
update_claude_settings_json "$TEST_DIR/settings.json" "english" "korean_plus_english"

if ! grep -q '"language": "english"' "$TEST_DIR/settings.json"; then
    echo "FAIL: Agent language not updated"
    exit 1
fi

if ! grep -q '"CLAUDE_CONTENT_LANGUAGE": "korean_plus_english"' "$TEST_DIR/settings.json"; then
    echo "FAIL: Content language not updated"
    exit 1
fi

echo "update_claude_settings_json: PASS"

# Test guarded_template_copy
cat << 'EOF' > "$TEST_DIR/tmpl.md"
Language policy: {{AGENT_LANGUAGE_POLICY}}
EOF

guarded_template_copy "$TEST_DIR/tmpl.md" "$TEST_DIR/dest.md" "dest.md" "Korean"

if ! grep -q 'Language policy: Korean' "$TEST_DIR/dest.md"; then
    echo "FAIL: Template not rendered properly"
    exit 1
fi

if ! grep -q "dest.md" "$TEST_DIR/.claude/.install-manifest.json"; then
    echo "FAIL: Manifest not updated"
    exit 1
fi

echo "guarded_template_copy: PASS"

# Test manifest_copy_tree + manifest_prune_tracked
manifest_reset_managed_keys
mkdir -p "$TEST_DIR/tree-src/nested" "$TEST_DIR/tree-dest/nested"
echo "active" > "$TEST_DIR/tree-src/nested/active.md"
echo "stale" > "$TEST_DIR/tree-dest/stale.md"
_manifest_write "stale.md" "$(_manifest_hash "$TEST_DIR/tree-dest/stale.md")"

manifest_copy_tree "$TEST_DIR/tree-src" "$TEST_DIR/tree-dest" ""
manifest_prune_tracked "$TEST_DIR/tree-dest" >/dev/null

if [ ! -f "$TEST_DIR/tree-dest/nested/active.md" ]; then
    echo "FAIL: manifest_copy_tree did not copy active file"
    exit 1
fi
if [ -e "$TEST_DIR/tree-dest/stale.md" ]; then
    echo "FAIL: manifest_prune_tracked did not prune stale managed file"
    exit 1
fi
if ! grep -q "nested/active.md" "$TEST_DIR/.claude/.install-manifest.json"; then
    echo "FAIL: manifest_copy_tree did not track active key"
    exit 1
fi

echo "manifest_copy_tree/prune: PASS"

# Test that prune removes the directories it empties (#945). A retired file's
# directory goes, a directory that still holds a user file stays, the empty
# directory of an already-missing file goes, and the install root stays even
# when nothing is left in it. The manifest lives outside both roots so that it
# does not keep a root non-empty.
saved_manifest_path="$MANIFEST_PATH"
MANIFEST_PATH="$TEST_DIR/empty-dirs.manifest.json"
EMPTY_ROOT="$TEST_DIR/empty-root"
mkdir -p "$EMPTY_ROOT/commands" "$EMPTY_ROOT/keep/sub" "$EMPTY_ROOT/gone/deep"
echo "retired command" > "$EMPTY_ROOT/commands/_policy.md"
echo "retired rule" > "$EMPTY_ROOT/keep/sub/old.md"
echo "user file" > "$EMPTY_ROOT/keep/user.md"
manifest_seed_retired_managed "$EMPTY_ROOT" \
    "commands/_policy.md" "$(_manifest_hash "$EMPTY_ROOT/commands/_policy.md")" \
    "keep/sub/old.md" "$(_manifest_hash "$EMPTY_ROOT/keep/sub/old.md")" >/dev/null
_manifest_write "gone/deep/missing.md" "0000"
manifest_prune_removed "$EMPTY_ROOT" "current.md" >/dev/null
[ ! -e "$EMPTY_ROOT/commands" ] || { echo "FAIL: prune left the emptied commands/ directory"; exit 1; }
[ ! -e "$EMPTY_ROOT/keep/sub" ] || { echo "FAIL: prune left the emptied keep/sub/ directory"; exit 1; }
[ -f "$EMPTY_ROOT/keep/user.md" ] || { echo "FAIL: prune removed a user file"; exit 1; }
[ ! -e "$EMPTY_ROOT/gone" ] || { echo "FAIL: prune left the empty directory of a missing file"; exit 1; }

BARE_ROOT="$TEST_DIR/bare-root"
mkdir -p "$BARE_ROOT/only"
echo "retired" > "$BARE_ROOT/only/one.md"
_manifest_write "only/one.md" "$(_manifest_hash "$BARE_ROOT/only/one.md")"
manifest_prune_removed "$BARE_ROOT" "current.md" >/dev/null
[ ! -e "$BARE_ROOT/only" ] || { echo "FAIL: prune left the emptied only/ directory"; exit 1; }
[ -d "$BARE_ROOT" ] || { echo "FAIL: prune removed the install root"; exit 1; }
MANIFEST_PATH="$saved_manifest_path"
echo "manifest prune removes emptied directories: PASS"

# Test idempotent reset: english policy must remove .env.CLAUDE_CONTENT_LANGUAGE
# left over from a prior non-default selection.
if command -v jq >/dev/null 2>&1; then
    cat << 'EOF' > "$TEST_DIR/settings.json"
{"test": 1}
EOF
    update_claude_settings_json "$TEST_DIR/settings.json" "english" "korean_plus_english"
    if ! grep -q '"CLAUDE_CONTENT_LANGUAGE": "korean_plus_english"' "$TEST_DIR/settings.json"; then
        echo "FAIL: idempotent setup did not write CLAUDE_CONTENT_LANGUAGE"
        exit 1
    fi

    update_claude_settings_json "$TEST_DIR/settings.json" "english" "english"
    if grep -q 'CLAUDE_CONTENT_LANGUAGE' "$TEST_DIR/settings.json"; then
        echo "FAIL: idempotent reset did not remove CLAUDE_CONTENT_LANGUAGE"
        cat "$TEST_DIR/settings.json"
        exit 1
    fi
    if grep -q '"env"' "$TEST_DIR/settings.json"; then
        echo "FAIL: idempotent reset left an empty .env object"
        cat "$TEST_DIR/settings.json"
        exit 1
    fi
    echo "update_claude_settings_json idempotent reset: PASS"
else
    echo "update_claude_settings_json idempotent reset: SKIP (jq missing)"
fi

# Test MANIFEST_ELEVATE plumbing (#906).
#
# The enterprise tree on POSIX is root-owned, so its copies and its manifest
# write go through an elevation prefix. Real `sudo` cannot run here, so the
# prefix is a shim that records every invocation and then execs the command.
# That exercises the whole path -- argument passing, the temp-file manifest
# write, and the elevated placement -- without needing privilege. What it does
# NOT cover is sudo-specific behaviour (environment stripping, TTY prompts);
# the temp-file design exists precisely so the heredoc never runs under sudo.
manifest_reset_managed_keys
SHIM="$TEST_DIR/elevate-shim.sh"
SHIM_LOG="$TEST_DIR/elevate.log"
cat > "$SHIM" << 'SHIMEOF'
#!/bin/bash
printf '%s\n' "$1" >> "$ELEVATE_LOG"
exec "$@"
SHIMEOF
chmod +x "$SHIM"
export ELEVATE_LOG="$SHIM_LOG"
: > "$SHIM_LOG"

ENT_SRC="$TEST_DIR/ent-src"
ENT_DEST="$TEST_DIR/ent-dest"
mkdir -p "$ENT_SRC/rules"
echo "policy" > "$ENT_SRC/CLAUDE.md"
echo "rule one" > "$ENT_SRC/rules/security.md"

saved_manifest_path="$MANIFEST_PATH"
MANIFEST_PATH="$ENT_DEST/.install-manifest.json"
MANIFEST_ELEVATE="$SHIM"

_manifest_run mkdir -p "$ENT_DEST/rules"
manifest_copy_file "$ENT_SRC/CLAUDE.md" "$ENT_DEST/CLAUDE.md" "CLAUDE.md" || true
manifest_copy_tree "$ENT_SRC/rules" "$ENT_DEST/rules" "rules"

MANIFEST_ELEVATE=""
[ -f "$ENT_DEST/CLAUDE.md" ] || { echo "FAIL: elevated copy did not place CLAUDE.md"; exit 1; }
[ -f "$ENT_DEST/rules/security.md" ] || { echo "FAIL: elevated copy did not place rules tree"; exit 1; }
[ -f "$ENT_DEST/.install-manifest.json" ] || { echo "FAIL: elevated manifest write produced no manifest"; exit 1; }
grep -q '"CLAUDE.md"' "$ENT_DEST/.install-manifest.json" || { echo "FAIL: enterprise manifest missing CLAUDE.md key"; exit 1; }
grep -q '"rules/security.md"' "$ENT_DEST/.install-manifest.json" || { echo "FAIL: enterprise manifest missing rules key"; exit 1; }
# The key must be relative to the enterprise root, not to $HOME, or the two
# roots would collide on `CLAUDE.md`.
grep -q "$ENT_DEST" "$ENT_DEST/.install-manifest.json" && { echo "FAIL: enterprise manifest stored an absolute key"; exit 1; }
# Prove the shim actually ran; otherwise this whole case would pass on the
# unelevated path and assert nothing.
grep -q '^cp$' "$SHIM_LOG" || { echo "FAIL: elevation prefix was never used for cp"; exit 1; }
grep -q '^mkdir$' "$SHIM_LOG" || { echo "FAIL: elevation prefix was never used for mkdir"; exit 1; }
echo "MANIFEST_ELEVATE plumbing: PASS"

# Test that an unset MANIFEST_ELEVATE leaves no temp residue and still writes
# in place -- the property that makes this change a no-op for the global and
# project layers.
MANIFEST_PATH="$TEST_DIR/plain/.install-manifest.json"
mkdir -p "$TEST_DIR/plain"
echo "plain" > "$TEST_DIR/plain-src.md"
manifest_copy_file "$TEST_DIR/plain-src.md" "$TEST_DIR/plain/x.md" "x.md" || true
[ -f "$TEST_DIR/plain/x.md" ] || { echo "FAIL: unelevated copy did not place file"; exit 1; }
grep -q '"x.md"' "$MANIFEST_PATH" || { echo "FAIL: unelevated manifest write did not record key"; exit 1; }
before_log="$(wc -l < "$SHIM_LOG")"
[ "$before_log" -gt 0 ] || { echo "FAIL: shim log unexpectedly empty"; exit 1; }
MANIFEST_PATH="$saved_manifest_path"
echo "MANIFEST_ELEVATE unset is a no-op: PASS"

# merge_local_settings_keys: settings.json is published by replacing the
# destination wholesale, so anything the repo profile does not define was lost
# on every reinstall (#915). These cases pin which side wins per key.
MERGE_DIR="$TEST_DIR/merge"
mkdir -p "$MERGE_DIR"
cat > "$MERGE_DIR/profile.json" <<'JSON'
{ "description": "repo profile", "language": "korean", "effortLevel": "high",
  "permissions": { "allow": ["A"] },
  "hooks": { "PreToolUse": [{ "matcher": "Bash" }] },
  "env": { "MAX_MCP_OUTPUT_TOKENS": "4" } }
JSON
cat > "$MERGE_DIR/live.json" <<'JSON'
{ "description": "LOCALLY EDITED", "language": "english", "effortLevel": "xhigh",
  "model": "opus", "agentPushNotifEnabled": true,
  "permissions": { "allow": ["STALE"] },
  "hooks": { "PreToolUse": [{ "matcher": "STALE" }] },
  "env": { "MAX_MCP_OUTPUT_TOKENS": "99", "MY_LOCAL_VAR": "keep me" } }
JSON
cp "$MERGE_DIR/profile.json" "$MERGE_DIR/staged.json"
merged_keys="$(merge_local_settings_keys "$MERGE_DIR/staged.json" "$MERGE_DIR/live.json" | LC_ALL=C sort | tr '\n' ' ')"

merge_eq() {
    local label="$1" got="$2" want="$3"
    [ "$got" = "$want" ] || { echo "FAIL: $label (got '$got' want '$want')"; exit 1; }
}
merge_eq "repo description wins"       "$(jq -r .description "$MERGE_DIR/staged.json")" "repo profile"
merge_eq "repo language wins"          "$(jq -r .language "$MERGE_DIR/staged.json")" "korean"
merge_eq "repo permissions win"        "$(jq -c .permissions.allow "$MERGE_DIR/staged.json")" '["A"]'
merge_eq "repo hooks win"              "$(jq -r .hooks.PreToolUse[0].matcher "$MERGE_DIR/staged.json")" "Bash"
merge_eq "repo env value wins"         "$(jq -r .env.MAX_MCP_OUTPUT_TOKENS "$MERGE_DIR/staged.json")" "4"
merge_eq "unknown key carried"         "$(jq -r .model "$MERGE_DIR/staged.json")" "opus"
merge_eq "unknown bool carried"        "$(jq -r .agentPushNotifEnabled "$MERGE_DIR/staged.json")" "true"
merge_eq "runtime key carried"         "$(jq -r .effortLevel "$MERGE_DIR/staged.json")" "xhigh"
merge_eq "live-only env key carried"   "$(jq -r .env.MY_LOCAL_VAR "$MERGE_DIR/staged.json")" "keep me"
merge_eq "carried names are reported"  "$merged_keys" "agentPushNotifEnabled effortLevel env.MY_LOCAL_VAR model "

# Fresh machine: no deployed settings.json at all. The staged profile must come
# through untouched, and nothing may be reported as carried.
cp "$MERGE_DIR/profile.json" "$MERGE_DIR/staged2.json"
fresh_keys="$(merge_local_settings_keys "$MERGE_DIR/staged2.json" "$MERGE_DIR/absent.json")"
merge_eq "absent live file carries nothing" "$fresh_keys" ""
diff -q "$MERGE_DIR/profile.json" "$MERGE_DIR/staged2.json" > /dev/null \
    || { echo "FAIL: absent live file altered the staged profile"; exit 1; }

# An unparseable live file must not abort the install: the publish that follows
# replaces it wholesale, which is the pre-#915 behaviour.
cp "$MERGE_DIR/profile.json" "$MERGE_DIR/staged3.json"
printf 'not json at all' > "$MERGE_DIR/broken.json"
bad_keys="$(merge_local_settings_keys "$MERGE_DIR/staged3.json" "$MERGE_DIR/broken.json")"
merge_eq "unparseable live file carries nothing" "$bad_keys" ""
diff -q "$MERGE_DIR/profile.json" "$MERGE_DIR/staged3.json" > /dev/null \
    || { echo "FAIL: unparseable live file altered the staged profile"; exit 1; }
echo "merge_local_settings_keys: PASS"

# A retired env key (#974): the repo removed env.MAX_TEAMS in #969, so a live
# copy is dropped instead of being carried as machine-local, and
# retired_local_settings_keys names it for the installer's info line. Any other
# key the profile does not define is still carried.
cat > "$MERGE_DIR/live-retired.json" <<'JSON'
{ "env": { "MAX_TEAMS": "4", "SOME_LOCAL_KEY": "keep me" } }
JSON
cp "$MERGE_DIR/profile.json" "$MERGE_DIR/staged4.json"
retired_carried="$(merge_local_settings_keys "$MERGE_DIR/staged4.json" "$MERGE_DIR/live-retired.json")"
merge_eq "retired env key not carried" "$retired_carried" "env.SOME_LOCAL_KEY"
merge_eq "retired env key dropped"     "$(jq -r '.env | has("MAX_TEAMS")' "$MERGE_DIR/staged4.json")" "false"
merge_eq "other live-only env key kept" "$(jq -r .env.SOME_LOCAL_KEY "$MERGE_DIR/staged4.json")" "keep me"
retired_named="$(retired_local_settings_keys "$MERGE_DIR/staged4.json" "$MERGE_DIR/live-retired.json")"
merge_eq "retired env key named"       "$retired_named" "env.MAX_TEAMS"
retired_none="$(retired_local_settings_keys "$MERGE_DIR/staged4.json" "$MERGE_DIR/live.json")"
merge_eq "no retired key, nothing named" "$retired_none" ""
echo "merge_local_settings_keys retired env keys: PASS"

# Memory hooks only where memory sync is set up (#1024). Run against both real
# profiles, so a renamed hook or a new handler on the same entry shows up here.
MEM_DIR="$TEST_DIR/memory-hooks"
mkdir -p "$MEM_DIR"
unset CLAUDE_MEMORY_REPO_URL
# hook_names <settings.json>: event:file for every handler, sorted.
hook_names() {
    # tr drops the CR a native Windows jq writes before each newline (#1046).
    jq -r '(.hooks // {}) | to_entries[] | .key as $e | .value[] | .hooks[]
           | "\($e):\(.command | split(" ") | last | split("/") | last)"' "$1" \
        | tr -d '\r' | sort | tr '\n' ' ' | sed -e 's/ *$//'
}
one_line() { tr '\n' ' ' | sed -e 's/ *$//'; }

cp "$REPO_ROOT/global/settings.json" "$MEM_DIR/posix.json"
merge_eq "posix: memory hooks named" \
    "$(drop_memory_hooks_unless_synced "$MEM_DIR/posix.json" | one_line)" \
    "memory-write-guard.sh memory-integrity-check.sh memory-access-logger.sh"
merge_eq "posix: other hooks kept" "$(hook_names "$MEM_DIR/posix.json")" \
    "PreToolUse:dangerous-command-guard.sh PreToolUse:merge-gate-guard.sh SessionEnd:prune-permission-rules.sh"
merge_eq "posix: merge-gate-guard keeps its if" \
    "$(jq -r '.hooks.PreToolUse[] | .hooks[] | select(.command | contains("merge-gate-guard")) | .if' "$MEM_DIR/posix.json")" \
    "Bash(*gh pr merge*)"
merge_eq "posix: nothing outside hooks changes" \
    "$(jq -S 'del(.hooks)' "$MEM_DIR/posix.json")" "$(jq -S 'del(.hooks)' "$REPO_ROOT/global/settings.json")"

cp "$REPO_ROOT/global/settings.windows.json" "$MEM_DIR/windows.json"
merge_eq "windows: memory hooks named" \
    "$(drop_memory_hooks_unless_synced "$MEM_DIR/windows.json" | one_line)" \
    "edit-guard-dispatcher.ps1 memory-integrity-check.ps1 memory-access-logger.ps1"
# The Bash handler sources the dispatcher's first stage (#1041).
merge_eq "windows: other hooks kept" "$(hook_names "$MEM_DIR/windows.json")" \
    "PreToolUse:bash-guard-dispatcher.sh SessionEnd:prune-permission-rules.ps1"

# The Windows Edit|Write dispatcher is dropped whole, which is right only while
# memory-write-guard is the one guard it routes (#964). A new guard there must
# come with a change to MEMORY_HOOK_COMMANDS.
routed="$(grep -oE "guards\.Add\(@\{ name = '[A-Za-z-]+'" "$REPO_ROOT/adapters/claude/hooks/edit-guard-dispatcher.ps1" \
    | sed -E "s/.*'([A-Za-z-]+)'/\1/" | sort -u | one_line)"
merge_eq "edit-guard-dispatcher routes only memory-write-guard" "$routed" "memory-write-guard"

# Either signal of memory sync keeps the profile byte for byte.
mkdir -p "$HOME/.claude/memory-shared"
cp "$REPO_ROOT/global/settings.json" "$MEM_DIR/synced.json"
merge_eq "memory-shared present: nothing dropped" "$(drop_memory_hooks_unless_synced "$MEM_DIR/synced.json")" ""
cmp -s "$MEM_DIR/synced.json" "$REPO_ROOT/global/settings.json" \
    || { echo "FAIL: memory-shared present, but the profile changed"; exit 1; }
rmdir "$HOME/.claude/memory-shared"
cp "$REPO_ROOT/global/settings.json" "$MEM_DIR/url.json"
merge_eq "CLAUDE_MEMORY_REPO_URL set: nothing dropped" \
    "$(CLAUDE_MEMORY_REPO_URL=https://example.invalid/memory.git drop_memory_hooks_unless_synced "$MEM_DIR/url.json")" ""
cmp -s "$MEM_DIR/url.json" "$REPO_ROOT/global/settings.json" \
    || { echo "FAIL: CLAUDE_MEMORY_REPO_URL set, but the profile changed"; exit 1; }
echo "drop_memory_hooks_unless_synced: PASS"

# Temp files follow TMPDIR, and a helper that cannot create one says so
# (#1056). The shim stands in for a sandbox that allows writes under TMPDIR
# only: a bare mktemp fails there, and on macOS so does the -t form.
SHIM_DIR="$TEST_DIR/shim-bin"
mkdir -p "$SHIM_DIR"
cp "$REPO_ROOT/tests/scripts/lib/mktemp-sandbox-shim.sh" "$SHIM_DIR/mktemp"
chmod +x "$SHIM_DIR/mktemp"
MKTEMP_SHIM_REAL="$(command -v mktemp)"
MKTEMP_SHIM_LOG="$TEST_DIR/shim.log"
export MKTEMP_SHIM_REAL MKTEMP_SHIM_LOG
: "${TMPDIR:=/tmp}"
export TMPDIR
ORIG_PATH="$PATH"
PATH="$SHIM_DIR:$PATH"
hash -r

# 1. Writes allowed under TMPDIR only: every helper still does its work.
cp "$REPO_ROOT/global/settings.json" "$MEM_DIR/shim-drop.json"
merge_eq "TMPDIR-only: memory hooks removed" \
    "$(drop_memory_hooks_unless_synced "$MEM_DIR/shim-drop.json" | one_line)" \
    "memory-write-guard.sh memory-integrity-check.sh memory-access-logger.sh"
merge_eq "TMPDIR-only: other hooks kept" "$(hook_names "$MEM_DIR/shim-drop.json")" \
    "PreToolUse:dangerous-command-guard.sh PreToolUse:merge-gate-guard.sh SessionEnd:prune-permission-rules.sh"
cp "$MERGE_DIR/profile.json" "$MEM_DIR/shim-merge.json"
merge_eq "TMPDIR-only: machine-local keys carried" \
    "$(merge_local_settings_keys "$MEM_DIR/shim-merge.json" "$MERGE_DIR/live-retired.json")" "env.SOME_LOCAL_KEY"
echo '{"test": 1}' > "$MEM_DIR/shim-update.json"
update_claude_settings_json "$MEM_DIR/shim-update.json" "english" "korean_plus_english"
merge_eq "TMPDIR-only: language written" "$(jq -r .language "$MEM_DIR/shim-update.json")" "english"
guarded_template_copy "$TEST_DIR/tmpl.md" "$TEST_DIR/shim-dest.md" "shim-dest.md" "Korean"
merge_eq "TMPDIR-only: template rendered" "$(cat "$TEST_DIR/shim-dest.md")" "Language policy: Korean"
[ -s "$MKTEMP_SHIM_LOG" ] || { echo "FAIL: the mktemp shim was never called"; exit 1; }
if grep -vE "^mktemp (-d )?${TMPDIR%/}/" "$MKTEMP_SHIM_LOG"; then
    echo "FAIL: a helper called mktemp without a template under TMPDIR"
    exit 1
fi

# 2. No temp file at all: each helper fails with a message and leaves its
# target byte for byte. `|| status=$?` keeps set -e from ending the suite.
export MKTEMP_SHIM_DENY_ALL=1
# loud_failure <label> <target> <pristine copy> <command...>
loud_failure() {
    local label="$1" target="$2" pristine="$3" status=0 err="$TEST_DIR/helper.err"
    shift 3
    "$@" > /dev/null 2> "$err" || status=$?
    [ "$status" -ne 0 ] || { echo "FAIL: $label: returned 0 without a temp file"; exit 1; }
    [ -s "$err" ] || { echo "FAIL: $label: failed without a message on stderr"; exit 1; }
    cmp -s "$target" "$pristine" || { echo "FAIL: $label: the target file changed"; exit 1; }
}
cp "$REPO_ROOT/global/settings.json" "$MEM_DIR/deny-drop.json"
loud_failure "drop_memory_hooks_unless_synced" "$MEM_DIR/deny-drop.json" "$REPO_ROOT/global/settings.json" \
    drop_memory_hooks_unless_synced "$MEM_DIR/deny-drop.json"
cp "$MERGE_DIR/profile.json" "$MEM_DIR/deny-merge.json"
loud_failure "merge_local_settings_keys" "$MEM_DIR/deny-merge.json" "$MERGE_DIR/profile.json" \
    merge_local_settings_keys "$MEM_DIR/deny-merge.json" "$MERGE_DIR/live-retired.json"
echo '{"test": 1}' > "$MEM_DIR/deny-update.json"
cp "$MEM_DIR/deny-update.json" "$MEM_DIR/deny-update.orig"
loud_failure "update_claude_settings_json" "$MEM_DIR/deny-update.json" "$MEM_DIR/deny-update.orig" \
    update_claude_settings_json "$MEM_DIR/deny-update.json" "english" "korean_plus_english"
# The installers tell "no jq" (1) from a failed update (2).
update_status=0
update_claude_settings_json "$MEM_DIR/deny-update.json" "english" "korean_plus_english" 2> /dev/null || update_status=$?
merge_eq "update_claude_settings_json: status of a failed update" "$update_status" "2"
template_status=0
guarded_template_copy "$TEST_DIR/tmpl.md" "$TEST_DIR/deny-dest.md" "deny-dest.md" "Korean" 2> /dev/null || template_status=$?
merge_eq "guarded_template_copy: status of a failed render" "$template_status" "2"
[ ! -e "$TEST_DIR/deny-dest.md" ] || { echo "FAIL: guarded_template_copy wrote a file it could not render"; exit 1; }
unset MKTEMP_SHIM_DENY_ALL
PATH="$ORIG_PATH"
hash -r
echo "temp files follow TMPDIR, and a missing one is an error: PASS"

echo "All helper tests passed!"
exit 0
