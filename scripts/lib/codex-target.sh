#!/bin/bash
# codex-target.sh
# The Codex CLI target of scripts/install.sh and scripts/verify.sh (#1078).
# Sourced, not run. Off unless asked for: install.sh --codex / --codex-only
# (or INSTALL_CODEX=y|only), verify.sh --codex / --codex-only.
#
# What it installs, under $CODEX_HOME (default ~/.codex):
#   hooks/pre-tool-use.sh   the Codex entry, from adapters/codex/hooks/
#   hooks/guards/*.sh       the core guards, from core/guards/
#   hooks/lib/*.sh          the libraries they source, from core/guards/lib/
#   hooks.json              the PreToolUse registration of the entry
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude or .claude is read or written, and config.toml is
# never written: the registration lives in hooks.json, which Codex reads beside
# config.toml in the same layer (docs/guides/CODEX.md).
#
# hooks.json is replaced only when it is the file a previous run wrote, unedited.
# A hooks.json the user wrote, or edited after the install, is kept, and the
# registration goes to hooks.json.claude-config beside it with a note on how to
# merge it.
#
# Codex runs a hook from the user layer only after the user trusts it in the
# /hooks browser of an interactive session (X11); `codex exec` skips an
# untrusted hook without a message (Run Results, check 8). The trust record is
# the hash of the hook definition, stored in config.toml under
# [hooks.state."<path of hooks.json>:pre_tool_use:<group>:<handler>"] with the
# key trusted_hash (codex-rs/hooks/src/engine/discovery.rs and
# codex-rs/tui/src/hooks_rpc.rs, rust-v0.172.0). The hash covers the event,
# the matcher and the handler (command, timeout), not the script the command
# runs. verify reads config.toml only to say that no trust record exists at
# all; it cannot compute the hash, so it cannot tell a current record from a
# stale one.

CODEX_TARGET_ENTRY='pre-tool-use.sh'
CODEX_TARGET_TIMEOUT=30
CODEX_TARGET_ASIDE='hooks.json.claude-config'

codex_target_home() {
    printf '%s\n' "${CODEX_HOME:-$HOME/.codex}"
}

# codex_target_hooks_json <entry path>: the hooks.json this target registers.
codex_target_hooks_json() {
    local entry="$1" quoted
    # Codex runs the command with the user's shell (-lc); single quotes keep a
    # path with spaces in one word.
    quoted="'$(printf '%s' "$entry" | sed "s/'/'\\\\''/g")'"
    jq -n --arg cmd "bash $quoted" --argjson t "$CODEX_TARGET_TIMEOUT" '{
        description: "claude-config Codex guards (adapters/codex, #1078). Written by scripts/install.sh; a local edit is kept and the next version is written to hooks.json.claude-config.",
        hooks: {PreToolUse: [{matcher: "Bash", hooks: [{type: "command", command: $cmd, timeout: $t}]}]}
    }'
}

# install_codex_target <repo dir>
#   Installs the Codex target. Needs install-manifest.sh sourced and the
#   info/success/warning helpers of the caller. Returns 1 with a reason on
#   stderr when it cannot install.
install_codex_target() {
    local repo="$1" home hooks entry_src new_json placed="" status
    home="$(codex_target_home)"
    hooks="$home/hooks"
    entry_src="$repo/adapters/codex/hooks/$CODEX_TARGET_ENTRY"

    if [ ! -f "$entry_src" ] || [ ! -f "$repo/core/guards/dangerous-command-guard.sh" ]; then
        echo "Codex target: source missing ($entry_src or core/guards/)" >&2
        return 1
    fi
    # The entry reads the hook input with jq and blocks every Bash call
    # without it, so a registration without jq would stop all shell use.
    if ! command -v jq > /dev/null 2>&1; then
        echo "Codex target: jq is required by the hook entry and was not found; install jq and run again. Nothing was written." >&2
        return 1
    fi

    local prev_manifest="${MANIFEST_PATH:-}" prev_keys=()
    [ "${#MANIFEST_MANAGED_KEYS[@]}" -eq 0 ] || prev_keys=("${MANIFEST_MANAGED_KEYS[@]}")
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_reset_managed_keys

    mkdir -p "$hooks/guards" "$hooks/lib" || return 1
    manifest_copy_file "$entry_src" "$hooks/$CODEX_TARGET_ENTRY" "hooks/$CODEX_TARGET_ENTRY" 1 || true
    manifest_copy_files "$repo/core/guards" "$hooks/guards" "hooks/guards" "*.sh" 1
    manifest_copy_files "$repo/core/guards/lib" "$hooks/lib" "hooks/lib" "*.sh" 1

    new_json="$(manifest_mktemp codex-hooks)" || return 1
    codex_target_hooks_json "$hooks/$CODEX_TARGET_ENTRY" > "$new_json" || {
        rm -f "$new_json"
        echo "Codex target: hooks.json could not be built" >&2
        return 1
    }
    # Not in a command substitution: the keys it tracks must reach the prune.
    codex_target_place_hooks_json "$new_json" "$home"
    status="$CODEX_TARGET_PLACED"
    rm -f "$new_json"

    manifest_prune_tracked "$home"
    MANIFEST_PATH="$prev_manifest"
    MANIFEST_MANAGED_KEYS=()
    [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")

    success "Codex guards installed in $hooks (entry, guards/, lib/)"
    case "$status" in
        new) success "Codex hooks.json written: $home/hooks.json" ;;
        updated) success "Codex hooks.json updated: $home/hooks.json" ; placed=changed ;;
        current) info "Codex hooks.json already current: $home/hooks.json" ;;
        aside)
            warning "Codex hooks.json kept: it was not written by this installer, or it was edited since."
            warning "  The registration was written to $home/$CODEX_TARGET_ASIDE instead."
            echo "  To merge it, add the PreToolUse group of that file to the \"hooks\" object of"
            echo "  $home/hooks.json, or register the same command under [hooks] in config.toml."
            placed=aside
            ;;
    esac
    codex_target_trust_notice "$placed"
    return 0
}

# codex_target_place_hooks_json <new file> <codex home>
#   Sets CODEX_TARGET_PLACED to new, updated, current or aside.
codex_target_place_hooks_json() {
    local new="$1" home="$2" dest stored new_sha dest_sha
    dest="$home/hooks.json"
    new_sha="$(_manifest_hash "$new")"
    if [ ! -f "$dest" ]; then
        cp "$new" "$dest" && _manifest_write "hooks.json" "$new_sha"
        manifest_track_key "hooks.json"
        CODEX_TARGET_PLACED=new
        return
    fi
    dest_sha="$(_manifest_hash "$dest")"
    stored="$(_manifest_read "hooks.json")"
    if [ "$dest_sha" = "$new_sha" ]; then
        [ "$stored" = "$new_sha" ] || _manifest_write "hooks.json" "$new_sha"
        manifest_track_key "hooks.json"
        CODEX_TARGET_PLACED=current
        return
    fi
    if [ -n "$stored" ] && [ "$dest_sha" = "$stored" ]; then
        cp "$new" "$dest" && _manifest_write "hooks.json" "$new_sha"
        manifest_track_key "hooks.json"
        CODEX_TARGET_PLACED=updated
        return
    fi
    # Not ours, or ours with local edits. While it is tracked, keep the key so
    # the prune below does not delete an edited copy either.
    [ -z "$stored" ] || manifest_track_key "hooks.json"
    cp "$new" "$home/$CODEX_TARGET_ASIDE" && _manifest_write "$CODEX_TARGET_ASIDE" "$new_sha"
    manifest_track_key "$CODEX_TARGET_ASIDE"
    CODEX_TARGET_PLACED=aside
}

# codex_target_trust_notice <changed|aside|"">: changed when this run replaced
# a hooks.json it had written before.
codex_target_trust_notice() {
    echo ""
    warning "Codex runs these guards only after you trust the hook: start codex, open /hooks, and trust the PreToolUse hook."
    echo "  Until then the guards do not run, and codex exec skips them without a message."
    if [ "$1" = "changed" ]; then
        echo "  This run changed the hook definition in hooks.json, so trust it again if you had trusted it before."
    fi
    echo "  Codex hashes the hook definition (command, matcher, timeout), not the guard scripts:"
    echo "  a reinstall that changes only the scripts keeps the trust, and Codex does not ask again."
}

# verify_codex_target <repo dir>
#   Compares the installed Codex target with the repository. Sets
#   CODEX_VERIFY_OK, CODEX_VERIFY_DIFF and CODEX_VERIFY_MISS, and prints one
#   line per check with the caller's success/warning/error/info helpers.
verify_codex_target() {
    local repo="$1" home hooks src rel
    home="$(codex_target_home)"
    hooks="$home/hooks"
    CODEX_VERIFY_OK=0
    CODEX_VERIFY_DIFF=0
    CODEX_VERIFY_MISS=0

    info "Codex target: $home"
    _codex_verify_file "$repo/adapters/codex/hooks/$CODEX_TARGET_ENTRY" "$hooks/$CODEX_TARGET_ENTRY" "codex hooks/$CODEX_TARGET_ENTRY"
    for src in "$repo"/core/guards/*.sh; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _codex_verify_file "$src" "$hooks/guards/$rel" "codex hooks/guards/$rel"
    done
    for src in "$repo"/core/guards/lib/*.sh; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _codex_verify_file "$src" "$hooks/lib/$rel" "codex hooks/lib/$rel"
    done
    _codex_verify_registration "$home"
    _codex_verify_trust "$home"
}

_codex_verify_file() {
    local src="$1" dst="$2" label="$3"
    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        CODEX_VERIFY_MISS=$((CODEX_VERIFY_MISS + 1))
    elif cmp -s <(tr -d '\r' < "$src") <(tr -d '\r' < "$dst"); then
        success "SYNC: $label"
        CODEX_VERIFY_OK=$((CODEX_VERIFY_OK + 1))
    else
        error "DIFF: $label"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
    fi
}

# The registration counts when hooks.json, or the file written beside it,
# holds a PreToolUse command that runs the installed entry. The aside file is
# reported as a difference: Codex does not read it.
_codex_verify_registration() {
    local home="$1" entry label="codex hooks.json (PreToolUse registration)"
    entry="$home/hooks/$CODEX_TARGET_ENTRY"
    if ! command -v jq > /dev/null 2>&1; then
        error "DIFF: $label -- jq not found, so the registration cannot be read (the entry needs jq too)"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
        return
    fi
    if [ -f "$home/hooks.json" ] && jq -e --arg e "$entry" '
            [.hooks.PreToolUse[]? | .hooks[]? | select(.type == "command") | .command | strings
             | select(contains($e))] | length > 0' "$home/hooks.json" > /dev/null 2>&1; then
        success "SYNC: $label"
        CODEX_VERIFY_OK=$((CODEX_VERIFY_OK + 1))
    elif [ -f "$home/$CODEX_TARGET_ASIDE" ]; then
        error "DIFF: $label -- not registered in hooks.json; merge $home/$CODEX_TARGET_ASIDE into it (docs/guides/CODEX.md)"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
    else
        warning "MISS: $label"
        CODEX_VERIFY_MISS=$((CODEX_VERIFY_MISS + 1))
    fi
}

# Trust is reported, never counted: it is a step the user takes in Codex, and
# its state cannot be read in full from outside (see the header).
_codex_verify_trust() {
    local home="$1" config
    config="$home/config.toml"
    if [ ! -f "$config" ] || ! grep -q 'hooks\.json:pre_tool_use:' "$config" 2> /dev/null; then
        warning "TRUST: no Codex trust record for a hooks.json PreToolUse hook in $config;"
        echo "  the guards do not run until you trust them: start codex, open /hooks, trust the PreToolUse hook."
    else
        warning "TRUST: not checked -- config.toml holds a trust record, but whether it matches the current"
        echo "  hook definition cannot be computed here. Start codex and open /hooks: the PreToolUse hook"
        echo "  of $home/hooks.json must show as trusted, not as new or modified."
    fi
}
