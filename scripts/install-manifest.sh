#!/bin/bash
# install-manifest.sh
# Helpers for guarded copy with SHA-256 manifest, preserving local
# customizations across re-installs of bootstrap.sh.
#
# Usage (source this file):
#   source "$INSTALL_DIR/scripts/install-manifest.sh"
#   guarded_copy "$src" "$dest" "$key"
#
# Environment:
#   MANIFEST_PATH    override manifest location
#   BOOTSTRAP_FORCE  "1" bypasses the divergence prompt and overwrites

set -euo pipefail

MANIFEST_PATH="${MANIFEST_PATH:-$HOME/.claude/.install-manifest.json}"
MANIFEST_SCHEMA=1
MANIFEST_MANAGED_KEYS=()

# Detect an available JSON tool (python3 preferred, python fallback).
_manifest_json_tool=""
if command -v python3 >/dev/null 2>&1; then
    _manifest_json_tool="python3"
elif command -v python >/dev/null 2>&1; then
    _manifest_json_tool="python"
fi

manifest_available() {
    [ -n "$_manifest_json_tool" ]
}

# manifest_mktemp <name> [-d]
# Creates a temp file, or with -d a temp directory, under ${TMPDIR:-/tmp} and
# prints its path. The template is spelled out because a bare call, and on
# macOS the -t form as well, uses the per-user temp directory even when TMPDIR
# is set, and a sandbox that allows writes only under TMPDIR denies that
# directory (#1056). On failure it prints the reason on stderr and returns 1,
# so a caller cannot take a missing temp file for success.
manifest_mktemp() {
    local name="$1" kind="${2:-}" dir="${TMPDIR:-/tmp}" path
    dir="${dir%/}"
    if path="$(mktemp ${kind:+"-d"} "$dir/claude-$name.XXXXXX" 2>&1)"; then
        printf '%s\n' "$path"
        return 0
    fi
    printf 'install-manifest: cannot create a temp file under %s: %s\n' "$dir" "$path" >&2
    return 1
}

# _manifest_run <cmd> [args...]
# Runs a filesystem mutation, optionally through an elevation prefix.
#
# MANIFEST_ELEVATE is empty for every existing caller, and an empty value makes
# this collapse to `"$@"` -- the global and project layers therefore execute
# byte-identically to before. It is set only by install_enterprise, and only on
# the branch where $(dirname "$enterprise_dir") is not writable, so the managed
# policy tree (/etc/claude-code, /Library/Application Support/ClaudeCode) can be
# tracked without making the whole installer run as root.
#
# Deliberately unquoted so a caller can pass a multi-word prefix such as
# `sudo -n`. The value is set by this repo's own installer, never by user input.
_manifest_run() {
    if [ -n "${MANIFEST_ELEVATE:-}" ]; then
        # shellcheck disable=SC2086  # word splitting is the point; see above
        $MANIFEST_ELEVATE "$@"
    else
        "$@"
    fi
}

manifest_reset_managed_keys() {
    MANIFEST_MANAGED_KEYS=()
}

manifest_track_key() {
    local key="$1"
    [ -n "$key" ] || return 0
    MANIFEST_MANAGED_KEYS+=("$key")
}

_manifest_hash() {
    local file="$1"
    [ -f "$file" ] || return 1
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file" 2>/dev/null | awk '{print $1}'
    else
        return 1
    fi
}

_manifest_read() {
    local key="$1"
    [ -f "$MANIFEST_PATH" ] || return 0
    MANIFEST_PATH="$MANIFEST_PATH" KEY="$key" "$_manifest_json_tool" <<'PY'
import json, os
p = os.environ["MANIFEST_PATH"]
k = os.environ["KEY"]
try:
    with open(p) as f:
        m = json.load(f)
    print(m.get("files", {}).get(k, ""), end="")
except Exception:
    pass
PY
}

_manifest_write() {
    local key="$1" sha="$2" out="$MANIFEST_PATH"

    # Under elevation the manifest's directory is not writable by this process.
    # Build the merged document in a temp file and elevate only its placement:
    # reading the existing manifest needs no privilege, and keeping the Python
    # unprivileged avoids sudo stripping the inline environment variables the
    # heredoc depends on. Without elevation `out` is MANIFEST_PATH and the write
    # happens exactly where it always did.
    if [ -n "${MANIFEST_ELEVATE:-}" ]; then
        out="$(manifest_mktemp manifest)" || return 1
    fi

    _manifest_run mkdir -p "$(dirname "$MANIFEST_PATH")"
    MANIFEST_PATH="$MANIFEST_PATH" MANIFEST_OUT="$out" KEY="$key" SHA="$sha" \
    SCHEMA="$MANIFEST_SCHEMA" "$_manifest_json_tool" <<'PY'
import json, os
p = os.environ["MANIFEST_PATH"]
out = os.environ["MANIFEST_OUT"]
k = os.environ["KEY"]
v = os.environ["SHA"]
schema = int(os.environ["SCHEMA"])
try:
    with open(p) as f:
        m = json.load(f)
    if not isinstance(m, dict):
        m = {}
except Exception:
    m = {}
m["schema"] = schema
m.setdefault("files", {})[k] = v
with open(out, "w") as f:
    json.dump(m, f, indent=2, sort_keys=True)
    f.write("\n")
PY

    if [ "$out" != "$MANIFEST_PATH" ]; then
        _manifest_run cp "$out" "$MANIFEST_PATH"
        rm -f "$out"
    fi
}

# manifest_prune_removed <dest_root> <managed_key>...
# Deletes files that were tracked by a previous manifest but are absent from
# the current managed set, provided the deployed file still matches the stored
# hash. Locally edited files are preserved.
manifest_prune_removed() {
    local dest_root="$1"
    shift || true

    [ -d "$dest_root" ] || return 0
    [ -f "$MANIFEST_PATH" ] || return 0

    if [ "$#" -eq 0 ]; then
        echo "  Manifest prune skipped: no current managed files"
        return 0
    fi

    if ! manifest_available; then
        echo "  Manifest prune skipped: no JSON tool available"
        return 0
    fi

    MANIFEST_PATH="$MANIFEST_PATH" DEST_ROOT="$dest_root" "$_manifest_json_tool" - "$@" <<'PY'
import hashlib
import json
import os
import sys

manifest_path = os.environ["MANIFEST_PATH"]
dest_root = os.path.realpath(os.environ["DEST_ROOT"])
managed = set(sys.argv[1:])

try:
    with open(manifest_path) as f:
        manifest = json.load(f)
except Exception:
    print("  Manifest prune skipped: manifest unreadable")
    sys.exit(0)

files = manifest.get("files")
if not isinstance(files, dict):
    sys.exit(0)

changed = False


def remove_empty_parents(path):
    # Remove the directories above a pruned path while they are empty. Stop at
    # the first one that still holds anything and never remove dest_root.
    parent = os.path.dirname(path)
    while parent.startswith(dest_root + os.sep):
        try:
            if os.listdir(parent):
                break
            os.rmdir(parent)
        except OSError:
            break
        print("  Pruned empty directory: {}".format(
            os.path.relpath(parent, dest_root).replace(os.sep, "/")))
        parent = os.path.dirname(parent)


for key, stored_sha in sorted(list(files.items())):
    if key in managed:
        continue

    normalized = os.path.normpath(key)
    if (
        os.path.isabs(key)
        or normalized == os.pardir
        or normalized.startswith(os.pardir + os.sep)
    ):
        print("  Preserved removed managed entry with unsafe path: {}".format(key))
        continue

    dest = os.path.realpath(os.path.join(dest_root, normalized))
    if dest != dest_root and not dest.startswith(dest_root + os.sep):
        print("  Preserved removed managed entry outside install root: {}".format(key))
        continue

    if not os.path.exists(dest):
        del files[key]
        changed = True
        print("  Removed stale manifest entry for missing file: {}".format(key))
        remove_empty_parents(dest)
        continue

    if not os.path.isfile(dest):
        print("  Preserved removed managed path because it is not a file: {}".format(key))
        continue

    try:
        with open(dest, "rb") as f:
            current_sha = hashlib.sha256(f.read()).hexdigest()
    except OSError:
        print("  Preserved removed managed file; unable to read: {}".format(key))
        continue

    if current_sha == stored_sha:
        try:
            os.remove(dest)
        except OSError:
            print("  Preserved removed managed file; unable to delete: {}".format(key))
            continue
        del files[key]
        changed = True
        print("  Pruned removed managed file: {}".format(key))
        remove_empty_parents(dest)
    else:
        print("  Preserved locally edited removed managed file: {}".format(key))

if changed:
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2, sort_keys=True)
        f.write("\n")
PY
}

manifest_prune_tracked() {
    local dest_root="$1"
    manifest_prune_removed "$dest_root" "${MANIFEST_MANAGED_KEYS[@]}"
}

# manifest_edited_keys <dest_root>
# Prints, one per line, the keys of MANIFEST_PATH whose file exists and differs
# from the stored hash: a file the user edited after the install, which a
# reinstall keeps (#1083).
manifest_edited_keys() {
    local dest_root="$1"
    [ -f "$MANIFEST_PATH" ] || return 0
    manifest_available || return 0
    MANIFEST_PATH="$MANIFEST_PATH" DEST_ROOT="$dest_root" "$_manifest_json_tool" <<'PY'
import hashlib, json, os
root = os.path.realpath(os.environ["DEST_ROOT"])
try:
    with open(os.environ["MANIFEST_PATH"]) as f:
        files = json.load(f).get("files", {})
except Exception:
    files = {}
for key, sha in sorted(files.items() if isinstance(files, dict) else []):
    path = os.path.realpath(os.path.join(root, os.path.normpath(key)))
    if not path.startswith(root + os.sep) or not os.path.isfile(path):
        continue
    with open(path, "rb") as f:
        if hashlib.sha256(f.read()).hexdigest() != sha:
            print(key)
PY
}

# manifest_remove_tracked <dest_root>
# Uninstall (#1083): deletes every file MANIFEST_PATH tracks under dest_root
# that still matches its stored hash, with the directories this leaves empty
# (never dest_root itself). A file edited since the install is kept and stays
# in the manifest; the manifest is deleted when it tracks nothing more.
# Prints one line per file and a closing count.
manifest_remove_tracked() {
    local dest_root="$1"
    [ -f "$MANIFEST_PATH" ] || return 0
    if ! manifest_available; then
        echo "  Nothing removed: no JSON tool (python3) to read $MANIFEST_PATH" >&2
        return 1
    fi
    MANIFEST_PATH="$MANIFEST_PATH" DEST_ROOT="$dest_root" "$_manifest_json_tool" <<'PY'
import hashlib, json, os
manifest_path = os.environ["MANIFEST_PATH"]
root = os.path.realpath(os.environ["DEST_ROOT"])
try:
    with open(manifest_path) as f:
        manifest = json.load(f)
    files = manifest.get("files", {})
except Exception:
    print("  Nothing removed: the manifest is unreadable: " + manifest_path)
    raise SystemExit(0)
removed = kept = 0
for key, sha in sorted(list(files.items())):
    path = os.path.realpath(os.path.join(root, os.path.normpath(key)))
    if os.path.isabs(key) or not path.startswith(root + os.sep):
        print("  Kept (path outside the install root): " + key)
        kept += 1
        continue
    if not os.path.exists(path):
        del files[key]
        continue
    try:
        with open(path, "rb") as f:
            current = hashlib.sha256(f.read()).hexdigest()
    except OSError:
        current = ""
    if current != sha:
        print("  Kept (edited since the install): " + key)
        kept += 1
        continue
    os.remove(path)
    del files[key]
    removed += 1
    print("  Removed: " + key)
    parent = os.path.dirname(path)
    while parent.startswith(root + os.sep):
        try:
            if os.listdir(parent):
                break
            os.rmdir(parent)
        except OSError:
            break
        parent = os.path.dirname(parent)
if files:
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2, sort_keys=True)
        f.write("\n")
else:
    os.remove(manifest_path)
print("  {} file(s) removed, {} kept".format(removed, kept))
PY
}

_manifest_safe_dest() {
    local dest_root="$1" key="$2"
    case "$key" in
        /*|../*|*/../*|..)
            return 1
            ;;
    esac
    printf '%s/%s\n' "$dest_root" "$key"
}

# manifest_seed_retired_managed <dest_root> (<key> <sha256>)...
# Adds manifest ownership for known retired files only when the deployed file
# still byte-matches the historical upstream copy. The next prune pass can then
# remove it while locally edited retired files remain untouched.
manifest_seed_retired_managed() {
    local dest_root="$1"
    shift || true

    [ -d "$dest_root" ] || return 0
    manifest_available || return 0

    while [ "$#" -ge 2 ]; do
        local key="$1" retired_sha="$2" dest current_sha current_lf_sha stored_sha
        shift 2

        stored_sha=$(_manifest_read "$key")
        [ -n "$stored_sha" ] && continue

        dest=$(_manifest_safe_dest "$dest_root" "$key") || {
            echo "  Manifest prune: skipped unsafe retired path: $key"
            continue
        }
        [ -f "$dest" ] || continue

        current_sha=$(_manifest_hash "$dest") || current_sha=""
        current_lf_sha=""
        if command -v shasum >/dev/null 2>&1; then
            current_lf_sha=$(tr -d '\r' < "$dest" | shasum -a 256 2>/dev/null | awk '{print $1}')
        elif command -v sha256sum >/dev/null 2>&1; then
            current_lf_sha=$(tr -d '\r' < "$dest" | sha256sum 2>/dev/null | awk '{print $1}')
        fi
        if [ -n "$current_sha" ] && [ "$current_sha" = "$retired_sha" ]; then
            _manifest_write "$key" "$retired_sha"
            echo "  Manifest prune: matched retired managed file: $key"
        elif [ -n "$current_lf_sha" ] && [ "$current_lf_sha" = "$retired_sha" ]; then
            _manifest_write "$key" "$current_sha"
            echo "  Manifest prune: matched retired managed file: $key"
        else
            echo "  Manifest prune: preserved locally edited retired file: $key"
        fi
    done
}

manifest_copy_file() {
    local src="$1" dest="$2" key="$3" executable="${4:-0}"
    [ -f "$src" ] || return 0
    _manifest_run mkdir -p "$(dirname "$dest")"

    if guarded_copy "$src" "$dest" "$key"; then
        [ "$executable" = "1" ] && _manifest_run chmod +x "$dest"
        manifest_track_key "$key"
        return 0
    fi

    manifest_track_key "$key"
    return 1
}

manifest_copy_files() {
    local src_dir="$1" dest_dir="$2" key_prefix="$3" pattern="${4:-*}" executable="${5:-0}"
    local src base key dest

    [ -d "$src_dir" ] || return 0
    _manifest_run mkdir -p "$dest_dir"

    for src in "$src_dir"/$pattern; do
        [ -f "$src" ] || continue
        base="$(basename "$src")"
        key="${key_prefix:+$key_prefix/}$base"
        dest="$dest_dir/$base"
        manifest_copy_file "$src" "$dest" "$key" "$executable" || true
    done
}

manifest_copy_tree() {
    local src_dir="$1" dest_dir="$2" key_prefix="$3" executable="${4:-0}"
    local src rel key dest

    [ -d "$src_dir" ] || return 0
    _manifest_run mkdir -p "$dest_dir"

    while IFS= read -r src; do
        [ -f "$src" ] || continue
        rel="${src#$src_dir/}"
        key="${key_prefix:+$key_prefix/}$rel"
        dest="$dest_dir/$rel"
        manifest_copy_file "$src" "$dest" "$key" "$executable" || true
    done < <(find "$src_dir" -type f 2>/dev/null)
}

# guarded_copy <src> <dest> <key>
# Returns 0 when the file was copied (or no change needed), 1 when the
# local file was kept by user choice.
guarded_copy() {
    local src="$1" dest="$2" key="$3"
    [ -f "$src" ] || return 0

    # Fall back to unconditional copy if no JSON tool is available.
    if ! manifest_available; then
        _manifest_run cp "$src" "$dest"
        return 0
    fi

    # Destination missing — first install; copy and record.
    if [ ! -f "$dest" ]; then
        _manifest_run cp "$src" "$dest"
        local sha
        sha=$(_manifest_hash "$src")
        [ -n "$sha" ] && _manifest_write "$key" "$sha"
        return 0
    fi

    local src_sha dest_sha stored_sha
    src_sha=$(_manifest_hash "$src")
    dest_sha=$(_manifest_hash "$dest")
    stored_sha=$(_manifest_read "$key")

    # Nothing to copy. Record the source hash whenever the stored one differs:
    # a file brought in line with the source by hand otherwise keeps an older
    # stored hash, and the next upstream change reports a local edit that does
    # not exist (#974).
    if [ -n "$src_sha" ] && [ "$src_sha" = "$dest_sha" ]; then
        [ "$stored_sha" != "$src_sha" ] && _manifest_write "$key" "$src_sha"
        return 0
    fi

    # Destination matches stored hash → safe upgrade, no local edits.
    if [ -n "$stored_sha" ] && [ "$dest_sha" = "$stored_sha" ]; then
        _manifest_run cp "$src" "$dest"
        _manifest_write "$key" "$src_sha"
        return 0
    fi

    # Divergence: destination differs from both source and stored hash.
    if [ "${BOOTSTRAP_FORCE:-0}" = "1" ]; then
        _manifest_run cp "$src" "$dest"
        _manifest_write "$key" "$src_sha"
        return 0
    fi

    echo ""
    echo "  Local changes detected in: $dest"
    echo "  Incoming version differs from both local and the last install."
    if command -v diff >/dev/null 2>&1; then
        diff -u "$dest" "$src" 2>/dev/null | head -40 || true
    fi
    local choice
    read -r -p "  [k]eep local / [o]verwrite (default: keep): " choice
    choice=${choice:-k}

    case "$choice" in
        o|O)
            _manifest_run cp "$src" "$dest"
            _manifest_write "$key" "$src_sha"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# guarded_template_copy <src_tmpl> <dest> <key> <display_lang>
# Returns 0 when the rendered file was copied, 1 when the local file was
# kept, and 2 when the template could not be rendered (no temp file).
guarded_template_copy() {
    local src_tmpl="$1" dest="$2" key="$3" display_lang="$4"
    [ -f "$src_tmpl" ] || return 0

    local tmp_lang
    # Status 2 is a failure to render, apart from 1, which guarded_copy uses
    # for "the local file was kept".
    tmp_lang="$(manifest_mktemp language)" || return 2
    # Strip the developer-only tmpl-contract comment line so it does not leak
    # into the rendered .md (issue #773, parity with the #771 render_policy_tmpl fix).
    sed -e "/tmpl-contract/d" -e "s/{{AGENT_LANGUAGE_POLICY}}/$display_lang/g" "$src_tmpl" > "$tmp_lang"
    
    local result
    if guarded_copy "$tmp_lang" "$dest" "$key"; then
        result=0
    else
        result=1
    fi
    rm -f "$tmp_lang"
    return "$result"
}

# Keys the repo profile owns unconditionally (parity with $SettingsPolicyKeys
# in install-manifest.ps1): `language` is chosen by the install-time policy
# prompt, and `permissions` / `hooks` must not survive an intentional repo
# change as a stale local block.
SETTINGS_POLICY_KEYS='["language","permissions","hooks"]'

# Repo-defined keys that are nonetheless runtime state. `effortLevel` ships a
# default in both profiles but is written by the in-app /effort control, so a
# reinstall resetting it is the bug this list exists to prevent. Keep it short:
# every entry is a key the repo can no longer change for existing installs.
# See docs/install.md, "Machine-local settings keys".
SETTINGS_RUNTIME_KEYS='["effortLevel"]'

# env keys the repo profile used to ship and has removed (parity with
# $SettingsRetiredEnvKeys in install-manifest.ps1). Nothing reads them any
# more, so a live copy is dropped instead of being carried forward as
# machine-local, and the installer says so. `MAX_TEAMS` went with
# team-limit-guard in #969 (#974).
SETTINGS_RETIRED_ENV_KEYS='["MAX_TEAMS"]'

# merge_local_settings_keys <staged_path> <live_path>
# Carry machine-local top-level keys from the deployed settings.json into a
# staged copy of the repo profile. Mirrors Merge-LocalSettingsKeys; see its
# comment block for the rule order. Prints the carried key names, one per line.
# Returns 1, with the staged file unchanged and a message on stderr, when
# there are keys to carry and the merged file cannot be written.
merge_local_settings_keys() {
    local staged="$1" live="$2"
    [ -f "$staged" ] || return 0
    [ -f "$live" ] || return 0
    command -v jq > /dev/null 2>&1 || return 0

    # Both passes read the live file with SETTINGS_RETIRED_ENV_KEYS already
    # removed from its env, so a retired key is neither carried nor reported.
    local carried
    carried="$(jq -r -n --slurpfile s "$staged" --slurpfile l "$live" \
        --argjson policy "$SETTINGS_POLICY_KEYS" \
        --argjson runtime "$SETTINGS_RUNTIME_KEYS" \
        --argjson retired "$SETTINGS_RETIRED_ENV_KEYS" '
        ($s[0]) as $st
        | ($l[0] | if (.env | type) == "object"
                   then .env |= with_entries(select(.key as $k | ($retired | index($k)) | not))
                   else . end) as $lv
        | [ ($lv | keys_unsorted)[] as $k
            | select(($policy | index($k)) | not)
            | select($k != "env")
            | select((($st | has($k)) | not) or (($runtime | index($k)) != null))
            | $k ]
          + [ (($lv.env // {}) | keys_unsorted)[] as $k
              | select((($st.env // {}) | has($k)) | not)
              | "env." + $k ]
        | .[]
    ' 2> /dev/null | tr -d '\r')" || return 0
    [ -n "$carried" ] || return 0

    # Without the temp file the staged profile would be published without the
    # machine-local keys, so this is a failure, not "nothing to carry" (#1056).
    local tmpfile
    tmpfile="$(manifest_mktemp settings)" || return 1
    if jq -n --slurpfile s "$staged" --slurpfile l "$live" \
        --argjson policy "$SETTINGS_POLICY_KEYS" \
        --argjson runtime "$SETTINGS_RUNTIME_KEYS" \
        --argjson retired "$SETTINGS_RETIRED_ENV_KEYS" '
        ($s[0]) as $st
        | ($l[0] | if (.env | type) == "object"
                   then .env |= with_entries(select(.key as $k | ($retired | index($k)) | not))
                   else . end) as $lv
        | reduce ($lv | keys_unsorted)[] as $k ($st;
            if ($policy | index($k)) then .
            elif $k == "env" then .
            elif (($st | has($k)) and (($runtime | index($k)) | not)) then .
            else .[$k] = $lv[$k]
            end)
        | if (($lv | has("env")) or ($st | has("env")))
          then .env = (($lv.env // {}) * ($st.env // {}))
          else . end
    ' > "$tmpfile" 2> /dev/null; then
        mv "$tmpfile" "$staged" || { rm -f "$tmpfile"; return 1; }
        printf '%s\n' "$carried"
    else
        rm -f "$tmpfile"
        printf 'install-manifest: cannot merge the machine-local keys into %s\n' "$staged" >&2
        return 1
    fi
}

# retired_local_settings_keys <staged_path> <live_path>
# Prints env.<key>, one per line, for each SETTINGS_RETIRED_ENV_KEYS entry the
# deployed settings.json still holds and the staged profile does not define:
# the keys merge_local_settings_keys drops. Mirrors
# Get-RetiredLocalSettingsKeys.
retired_local_settings_keys() {
    local staged="$1" live="$2"
    [ -f "$staged" ] || return 0
    [ -f "$live" ] || return 0
    command -v jq > /dev/null 2>&1 || return 0

    jq -r -n --slurpfile s "$staged" --slurpfile l "$live" \
        --argjson retired "$SETTINGS_RETIRED_ENV_KEYS" '
        ($s[0].env // {}) as $se
        | (($l[0].env // {}) | keys_unsorted)[] as $k
        | select(($retired | index($k)) != null)
        | select(($se | has($k)) | not)
        | "env." + $k
    ' 2> /dev/null | tr -d '\r' || return 0
}

# update_claude_settings_json <settings_json_path> <agent_language> <content_language>
# Returns 0 when the file was updated, 1 when there is no jq to update it
# with, and 2, with the file unchanged and a message on stderr, when the
# update itself failed.
update_claude_settings_json() {
    local settings_path="$1" agent_lang="$2" content_lang="$3"
    [ -f "$settings_path" ] || return 0

    if command -v jq >/dev/null 2>&1; then
        # The file is replaced only by a complete result. A caller runs this
        # inside an `if`, where set -e does not apply, so each step is checked
        # here: an unchecked temp file or jq failure used to end in a `mv`
        # of nothing and status 0 (#1056).
        local tmpfile ok=0
        tmpfile="$(manifest_mktemp settings)" || return 2
        if [ "$content_lang" != "english" ]; then
            jq --arg v "$content_lang" --arg lang "$agent_lang" \
               '.env = (.env // {}) | .env.CLAUDE_CONTENT_LANGUAGE = $v | .language = $lang' \
               "$settings_path" > "$tmpfile" || ok=1
        else
            # Idempotent reset for english policy
            jq --arg lang "$agent_lang" \
               'del(.env.CLAUDE_CONTENT_LANGUAGE) | if .env == {} then del(.env) else . end | .language = $lang' \
               "$settings_path" > "$tmpfile" || ok=1
        fi
        if [ "$ok" -ne 0 ] || ! mv "$tmpfile" "$settings_path"; then
            rm -f "$tmpfile"
            printf 'install-manifest: cannot update %s\n' "$settings_path" >&2
            return 2
        fi
        return 0
    else
        return 1
    fi
}

# Guard ask mode (#1094), off unless asked for. Parity with the functions of
# the same purpose in install-manifest.ps1.
#   ask      the default: the guards ask the user. Nothing is written.
#   resolve  env.CLAUDE_GUARD_ASK_MODE=resolve: an ask the model can resolve
#            itself is refused with the steps that resolve it (HOOKS.md).
#   auto     resolve, and auto mode with the profile below: the asks without
#            such steps, and every call no guard refuses, go to the auto mode
#            classifier instead of the user. env.CLAUDE_GUARD_AUTO_PROFILE=1
#            marks the profile for the hook entries, which give no decision
#            under auto mode only with it.
# The auto mode profile: permissions.defaultMode "auto" without
# permissions.disableAutoMode, and an autoMode block that keeps the built-in
# rules ("$defaults"), adds the guard's ask categories that have no remedy as
# soft_deny rules, and sets classifyAllShell, so that a narrow allow rule such
# as Bash(git push:*) no longer passes a command without the classifier.
# disableBypassPermissionsMode stays.
GUARD_ASK_MODES='ask resolve auto'
GUARD_AUTO_MODE_SOFT_DENY='[
  "$defaults",
  "Guard Ask - Recursive Local Delete: a recursive rm of the current directory, a parent directory, a glob over one of them, .git, the repository top level, a path outside the repository, or an absolute path outside a session temp directory",
  "Guard Ask - Stash Discard: git stash drop or git stash clear, which discard stashed changes for good",
  "Guard Ask - Remote Ref Delete: git push --delete, git push -d or git push <remote> :<ref>, which delete a branch or a tag on the remote",
  "Guard Ask - GitHub Resource Delete: gh <group> delete, gh release delete-asset, or gh api -X DELETE, which delete a GitHub resource for good"
]'

# guard_ask_mode_of_settings <settings_json_path>
# Prints the guard ask mode a settings.json holds: auto, resolve or ask. A
# missing or unreadable file, or no jq, is ask.
guard_ask_mode_of_settings() {
    local path="$1" mode=""
    if [ -f "$path" ] && command -v jq > /dev/null 2>&1; then
        mode="$(jq -r '
            if (.env.CLAUDE_GUARD_ASK_MODE? // "") != "resolve" then "ask"
            elif (.env.CLAUDE_GUARD_AUTO_PROFILE? // "") == "1" then "auto"
            else "resolve" end
        ' "$path" 2> /dev/null | tr -d '\r')" || mode=""
    fi
    case "$mode" in
        resolve|auto) printf '%s\n' "$mode" ;;
        *) printf 'ask\n' ;;
    esac
}

# apply_guard_ask_mode <settings_json_path> <mode>
# Writes <mode> into a staged settings.json, after merge_local_settings_keys,
# which carries env.CLAUDE_GUARD_ASK_MODE and autoMode over from the live file.
# ask removes env.CLAUDE_GUARD_ASK_MODE and env.CLAUDE_GUARD_AUTO_PROFILE and
# leaves the file untouched when it has neither; an autoMode block stays, inert while the profile disables auto
# mode. Returns 1, with the file unchanged and a message on stderr, on an
# unknown mode, without jq for a mode other than ask, or when the file cannot
# be written.
apply_guard_ask_mode() {
    local settings_path="$1" mode="$2"
    case " $GUARD_ASK_MODES " in
        *" $mode "*) ;;
        *)
            printf 'install-manifest: the guard ask mode must be ask, resolve or auto, not %s\n' "$mode" >&2
            return 1
            ;;
    esac
    [ -f "$settings_path" ] || return 0
    if ! command -v jq > /dev/null 2>&1; then
        [ "$mode" = ask ] && return 0
        printf 'install-manifest: jq is needed to write the guard ask mode %s\n' "$mode" >&2
        return 1
    fi
    if [ "$mode" = ask ] \
        && [ "$(jq -r '.env | type == "object" and (has("CLAUDE_GUARD_ASK_MODE") or has("CLAUDE_GUARD_AUTO_PROFILE"))' "$settings_path" 2> /dev/null | tr -d '\r')" != true ]; then
        return 0
    fi

    local tmpfile
    tmpfile="$(manifest_mktemp settings)" || return 1
    if jq --arg mode "$mode" --argjson soft "$GUARD_AUTO_MODE_SOFT_DENY" '
        if $mode == "ask" then
            del(.env.CLAUDE_GUARD_ASK_MODE, .env.CLAUDE_GUARD_AUTO_PROFILE)
            | if .env == {} then del(.env) else . end
        else
            .env = (.env // {}) | .env.CLAUDE_GUARD_ASK_MODE = "resolve"
            | del(.env.CLAUDE_GUARD_AUTO_PROFILE)
            | if $mode == "auto" then
                .env.CLAUDE_GUARD_AUTO_PROFILE = "1"
                | .permissions = ((.permissions // {}) | del(.disableAutoMode) | .defaultMode = "auto")
                | .autoMode = ((.autoMode // {})
                    | .classifyAllShell = true
                    | .soft_deny = reduce $soft[] as $r ((.soft_deny // []);
                        if any(.[]; . == $r) then . else . + [$r] end))
              else . end
        end
    ' "$settings_path" > "$tmpfile" 2> /dev/null && mv "$tmpfile" "$settings_path"; then
        return 0
    fi
    rm -f "$tmpfile"
    printf 'install-manifest: cannot write the guard ask mode into %s\n' "$settings_path" >&2
    return 1
}

# Hook handlers that only do work where memory sync is set up (#1024),
# matched as substrings of the handler command so one list covers both
# profiles. On Windows the Edit|Write entry runs edit-guard-dispatcher.ps1,
# whose routing table holds memory-write-guard alone since #964;
# tests/scripts/test-install-memory-hooks.sh fails if it gains another guard.
# Parity with $script:MemoryHookCommands in install-manifest.ps1.
MEMORY_HOOK_COMMANDS='["memory-write-guard","memory-integrity-check","memory-access-logger","edit-guard-dispatcher"]'

# memory_sync_configured
# True when ~/.claude/memory-shared exists, or when CLAUDE_MEMORY_REPO_URL is
# set for this run: install_memory_sync clones the repository only after
# settings.json is staged. Mirrors Test-MemorySyncConfigured.
memory_sync_configured() {
    [ -d "$HOME/.claude/memory-shared" ] || [ -n "${CLAUDE_MEMORY_REPO_URL:-}" ]
}

# drop_memory_hooks_unless_synced <settings_json_path>
# Without memory sync, removes the MEMORY_HOOK_COMMANDS handlers from a staged
# settings.json, with any matcher entry or event they leave empty. Each of
# those hooks exits early when ~/.claude/memory-shared is missing, but its
# process still starts, and memory-write-guard starts on every Edit and Write.
# Prints the file names of the removed commands, one per line. Without jq the
# file is left as it is, which keeps the hooks. Returns 1, with the file
# unchanged and a message on stderr, when there are hooks to remove and the
# filtered file cannot be written. Mirrors Remove-MemoryHooksUnlessSynced.
drop_memory_hooks_unless_synced() {
    local settings_path="$1"
    [ -f "$settings_path" ] || return 0
    memory_sync_configured && return 0
    command -v jq > /dev/null 2>&1 || return 0

    local def='def memory_hook: (.command // "") as $c | any($names[]; . as $n | $c | contains($n));'
    local removed
    removed="$(jq -r --argjson names "$MEMORY_HOOK_COMMANDS" "$def"'
        (.hooks // {} | if type == "object" then . else {} end)[][]?.hooks[]?
        | select(memory_hook) | .command | split(" ") | last | split("/") | last
    ' "$settings_path" 2> /dev/null | tr -d '\r')" || return 0
    [ -n "$removed" ] || return 0

    # There are hooks to remove from here on, so a missing temp file is a
    # failure: returning 0 left them registered without a word, and verify.sh
    # then compared the install with a profile that still held them (#1056).
    local tmpfile
    tmpfile="$(manifest_mktemp settings)" || return 1
    if jq --argjson names "$MEMORY_HOOK_COMMANDS" "$def"'
        .hooks |= (with_entries(
                .value |= (map(.hooks |= map(select(memory_hook | not)))
                           | map(select((.hooks | length) > 0))))
            | with_entries(select((.value | length) > 0)))
    ' "$settings_path" > "$tmpfile" 2> /dev/null; then
        mv "$tmpfile" "$settings_path" || { rm -f "$tmpfile"; return 1; }
        printf '%s\n' "$removed"
    else
        rm -f "$tmpfile"
        printf 'install-manifest: cannot remove the memory hooks from %s\n' "$settings_path" >&2
        return 1
    fi
}
