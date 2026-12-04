#!/bin/bash
# codex-target.sh
# The Codex CLI adapter of scripts/install.sh, bootstrap.sh and
# scripts/verify.sh (#1078, #1083). Sourced, not run. Chosen with --tools
# (or INSTALL_TOOLS) naming codex, by detection, or by the legacy --codex /
# --codex-only (INSTALL_CODEX=y|only); the shared tree under ~/.agents is
# installed by shared-instructions.sh, not here. install.sh --uninstall codex
# removes it again (uninstall_codex_target).
#
# What it installs, under $CODEX_HOME (default ~/.codex):
#   hooks/pre-tool-use.sh   the Codex entry, from adapters/codex/hooks/
#   hooks/guards/*.sh       the core guards, from core/guards/
#   hooks/lib/*.sh          the libraries they source, from core/guards/lib/
#   agents/*.toml           the agent roles, from adapters/codex/agents/ (#1081)
#   hooks.json              the PreToolUse registration of the entry
#   AGENTS.md               the shared global instructions (#1079), rendered
#                           from core/instructions/global.md.tmpl like
#                           ~/.agents/instructions.md; Codex expands no import
#                           and reads its global file from its home (X7)
#   config.toml             the template adapters/codex/config/config.posix.toml,
#                           only where no config.toml exists (#1078)
#   rules/default.rules     the command rules, from adapters/codex/rules/ (X13)
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude or .claude is read or written. The registration
# lives in hooks.json, which Codex reads beside config.toml in the same layer
# (docs/guides/CODEX.md), so the config.toml template holds no [hooks] table.
#
# hooks.json is replaced only when it is the file a previous run wrote, unedited.
# A hooks.json the user wrote, or edited after the install, is kept, and the
# registration goes to hooks.json.claude-config beside it with a note on how to
# merge it. AGENTS.md, config.toml and rules/default.rules are placed the same
# way: one the user wrote, or edited after the install, is kept, and the new
# text goes beside it (AGENTS.md.claude-config, config.toml.claude-config,
# rules/default.rules.claude-config). Codex edits two of them itself: it
# writes hook trust records to config.toml and the commands the user allows to
# rules/default.rules (X13), so after that a reinstall keeps them as edited.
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
# The .claude-config suffix keeps the repository's name before #1085: files
# that earlier installs wrote beside carry it, and verify looks for them by
# that name, so it does not follow the rename.
# The description written to hooks.json keeps the old name too: it is part
# of the installed file, and a changed hooks.json may need the hook trusted
# again in Codex.
CODEX_TARGET_ASIDE='hooks.json.claude-config'
CODEX_TARGET_AGENTS_ASIDE='AGENTS.md.claude-config'
CODEX_TARGET_CONFIG_TEMPLATE='adapters/codex/config/config.posix.toml'
CODEX_TARGET_CONFIG_ASIDE='config.toml.claude-config'
CODEX_TARGET_RULES='rules/default.rules'
CODEX_TARGET_RULES_ASIDE='rules/default.rules.claude-config'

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
    # The agent roles generated by tools/gen_agents.py (#1081); an agent file
    # the user wrote under the same name is kept.
    manifest_copy_files "$repo/adapters/codex/agents" "$home/agents" "agents" "*.toml" 0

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

    codex_target_install_agents_md "$repo" "$home" || {
        MANIFEST_PATH="$prev_manifest"
        MANIFEST_MANAGED_KEYS=()
        [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")
        return 1
    }
    codex_target_install_config "$repo/$CODEX_TARGET_CONFIG_TEMPLATE" "$home"
    codex_target_install_rules "$repo" "$home"

    manifest_prune_tracked "$home"
    MANIFEST_PATH="$prev_manifest"
    MANIFEST_MANAGED_KEYS=()
    [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")

    success "Codex guards installed in $hooks (entry, guards/, lib/)"
    success "Codex agent roles installed in $home/agents"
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
    _codex_target_place "$1" "$2" "hooks.json" "$CODEX_TARGET_ASIDE"
}

# _codex_target_place <new file> <codex home> <name> <aside name>
#   Writes <name> when it is missing or is the unedited file of an earlier
#   run; otherwise writes <aside name> beside it. Sets CODEX_TARGET_PLACED to
#   new, updated, current or aside.
_codex_target_place() {
    local new="$1" home="$2" name="$3" aside="$4" dest stored new_sha dest_sha
    dest="$home/$name"
    new_sha="$(_manifest_hash "$new")"
    if [ ! -f "$dest" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        CODEX_TARGET_PLACED=new
        return
    fi
    dest_sha="$(_manifest_hash "$dest")"
    stored="$(_manifest_read "$name")"
    if [ "$dest_sha" = "$new_sha" ]; then
        [ "$stored" = "$new_sha" ] || _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        CODEX_TARGET_PLACED=current
        return
    fi
    if [ -n "$stored" ] && [ "$dest_sha" = "$stored" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        CODEX_TARGET_PLACED=updated
        return
    fi
    # Not ours, or ours with local edits. While it is tracked, keep the key so
    # the prune below does not delete an edited copy either.
    [ -z "$stored" ] || manifest_track_key "$name"
    cp "$new" "$home/$aside" && _manifest_write "$aside" "$new_sha"
    manifest_track_key "$aside"
    CODEX_TARGET_PLACED=aside
}

# codex_target_install_agents_md <repo dir> <codex home>
#   Renders the shared global instructions for CONTENT_LANGUAGE (english when
#   unset) and places them as AGENTS.md. Warns when the text is at or above
#   the 32 KiB Codex reads by default (X8).
codex_target_install_agents_md() {
    local repo="$1" home="$2" tmp size
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(manifest_mktemp codex-agents)" || return 1
    if ! shared_instructions_render "$repo" global "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    size="$(wc -c < "$tmp" | tr -d ' ')"
    _codex_target_place "$tmp" "$home" "AGENTS.md" "$CODEX_TARGET_AGENTS_ASIDE"
    rm -f "$tmp"
    # A mktemp copy is 0600; the instructions are a world-readable document,
    # like ~/.agents/instructions.md.
    case "$CODEX_TARGET_PLACED" in
        new|updated) chmod 644 "$home/AGENTS.md" ;;
        aside) chmod 644 "$home/$CODEX_TARGET_AGENTS_ASIDE" ;;
    esac
    case "$CODEX_TARGET_PLACED" in
        new|updated) success "Codex AGENTS.md written: $home/AGENTS.md (shared instructions, $size bytes)" ;;
        current) info "Codex AGENTS.md already current: $home/AGENTS.md" ;;
        aside)
            warning "Codex AGENTS.md kept: it was not written by this installer, or it was edited since."
            warning "  The shared instructions were written to $home/$CODEX_TARGET_AGENTS_ASIDE instead."
            echo "  Codex reads only AGENTS.md: copy the parts you want from that file into it."
            ;;
    esac
    if [ "$size" -ge "$SHARED_INSTRUCTIONS_CODEX_LIMIT" ]; then
        warning "The shared instructions are $size bytes; Codex reads at most $SHARED_INSTRUCTIONS_CODEX_LIMIT by default (project_doc_max_bytes)."
    fi
    return 0
}

# codex_target_install_config <template> <codex home>
#   Writes the template as config.toml where there is none, or where it is the
#   unedited file of an earlier install; otherwise keeps config.toml and writes
#   the template beside it. A config.toml that was there before is the user's
#   own settings, so it is never replaced (#1078).
codex_target_install_config() {
    local template="$1" home="$2"
    _codex_target_place "$template" "$home" "config.toml" "$CODEX_TARGET_CONFIG_ASIDE"
    case "$CODEX_TARGET_PLACED" in
        new) success "Codex config.toml written from the template: $home/config.toml" ;;
        updated) success "Codex config.toml updated to the current template: $home/config.toml" ;;
        current) info "Codex config.toml already the current template: $home/config.toml" ;;
        aside)
            warning "Codex config.toml kept: it was not written by this installer, or it was edited since"
            warning "  (Codex writes its hook trust records there). The template was written to $home/$CODEX_TARGET_CONFIG_ASIDE."
            echo "  Copy the keys you want from that file into config.toml; Codex reads only config.toml."
            ;;
    esac
}

# codex_target_install_rules <repo dir> <codex home>
#   Places the command rules as rules/default.rules, the same way.
codex_target_install_rules() {
    local repo="$1" home="$2"
    mkdir -p "$home/rules" || return 1
    _codex_target_place "$repo/adapters/codex/$CODEX_TARGET_RULES" "$home" "$CODEX_TARGET_RULES" "$CODEX_TARGET_RULES_ASIDE"
    case "$CODEX_TARGET_PLACED" in
        new | updated) success "Codex command rules written: $home/$CODEX_TARGET_RULES" ;;
        current) info "Codex command rules already current: $home/$CODEX_TARGET_RULES" ;;
        aside)
            warning "Codex rules/default.rules kept: it was not written by this installer, or it was edited since"
            warning "  (Codex adds the commands you allow to it). The rules were written to $home/$CODEX_TARGET_RULES_ASIDE."
            echo "  Codex loads only .rules files: copy the prefix_rule blocks of that file into rules/default.rules."
            ;;
    esac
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
    for src in "$repo"/adapters/codex/agents/*.toml; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _codex_verify_file "$src" "$home/agents/$rel" "codex agents/$rel"
    done
    _codex_verify_registration "$home"
    _codex_verify_agents_md "$repo" "$home"
    _codex_verify_config "$repo/$CODEX_TARGET_CONFIG_TEMPLATE" "$home"
    _codex_verify_rules "$repo/adapters/codex/$CODEX_TARGET_RULES" "$home"
    _codex_verify_trust "$home"
}

# config.toml is the user's settings file, and Codex writes to it too (trust
# records, project trust), so a config.toml that is not the template is
# reported, never counted. Only a missing config.toml is a MISS.
_codex_verify_config() {
    local template="$1" home="$2" label="codex config.toml (template)"
    if [ ! -f "$home/config.toml" ]; then
        warning "MISS: $label"
        CODEX_VERIFY_MISS=$((CODEX_VERIFY_MISS + 1))
    elif cmp -s <(tr -d '\r' < "$template") <(tr -d '\r' < "$home/config.toml"); then
        success "SYNC: $label"
        CODEX_VERIFY_OK=$((CODEX_VERIFY_OK + 1))
    elif [ -f "$home/$CODEX_TARGET_CONFIG_ASIDE" ]; then
        info "INFO: $label -- config.toml is kept as yours; the template is in $home/$CODEX_TARGET_CONFIG_ASIDE (not counted)"
    else
        info "INFO: $label -- config.toml differs from the template, as it does once Codex records hook trust (not counted)"
    fi
}

# rules/default.rules counts when it holds every prefix_rule block of the
# repository's file, byte for byte: Codex appends the commands the user allows
# to the same file (X13), so the rest of it is not compared.
_codex_verify_rules() {
    local src="$1" home="$2" label="codex rules/default.rules (command rules)"
    local dst text block="" line missing=0
    dst="$home/$CODEX_TARGET_RULES"
    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        CODEX_VERIFY_MISS=$((CODEX_VERIFY_MISS + 1))
        return
    fi
    text="$(tr -d '\r' < "$dst")"
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        case "$line" in
            'prefix_rule('*) block="$line" ;;
            ')')
                if [ -n "$block" ]; then
                    block="$block"$'\n'"$line"
                    case "$text" in *"$block"*) ;; *) missing=$((missing + 1)) ;; esac
                    block=""
                fi
                ;;
            *) [ -z "$block" ] || block="$block"$'\n'"$line" ;;
        esac
    done < "$src"
    if [ "$missing" -eq 0 ]; then
        success "SYNC: $label"
        CODEX_VERIFY_OK=$((CODEX_VERIFY_OK + 1))
    elif [ -f "$home/$CODEX_TARGET_RULES_ASIDE" ]; then
        error "DIFF: $label -- $missing rule(s) missing; they are in $home/$CODEX_TARGET_RULES_ASIDE, which Codex does not load"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
    else
        error "DIFF: $label -- $missing rule(s) missing"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
    fi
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

# AGENTS.md counts when it is the shared text rendered for one of the content
# language policies: verify does not read ~/.claude, where the chosen policy is
# recorded. The aside file is reported as a difference: Codex does not read it.
_codex_verify_agents_md() {
    local repo="$1" home="$2" label="codex AGENTS.md (shared instructions)" tmp policy
    if [ ! -f "$home/AGENTS.md" ]; then
        warning "MISS: $label"
        CODEX_VERIFY_MISS=$((CODEX_VERIFY_MISS + 1))
        return
    fi
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(mktemp "${TMPDIR:-/tmp}/codex-verify.XXXXXX")" || {
        error "DIFF: $label -- could not render the shared instructions"
        CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
        return
    }
    while IFS= read -r policy; do
        CONTENT_LANGUAGE="$policy" shared_instructions_render "$repo" global "$tmp" 2> /dev/null || continue
        if cmp -s <(tr -d '\r' < "$tmp") <(tr -d '\r' < "$home/AGENTS.md"); then
            rm -f "$tmp"
            success "SYNC: $label (rendered: $policy)"
            CODEX_VERIFY_OK=$((CODEX_VERIFY_OK + 1))
            return
        fi
    done < <(all_policy_values)
    rm -f "$tmp"
    if [ -f "$home/$CODEX_TARGET_AGENTS_ASIDE" ]; then
        error "DIFF: $label -- AGENTS.md is not the shared text; it is in $home/$CODEX_TARGET_AGENTS_ASIDE, which Codex does not read"
    else
        error "DIFF: $label"
    fi
    CODEX_VERIFY_DIFF=$((CODEX_VERIFY_DIFF + 1))
}

# uninstall_codex_target
#   Removes what install_codex_target wrote, by its manifest: each file that
#   still has the installed bytes. A file edited since the install (config.toml
#   once Codex has written a trust record to it, rules/default.rules once Codex
#   has added an allowed command), a hooks.json, AGENTS.md, config.toml or
#   rules/default.rules the installer did not write, ~/.agents and ~/.claude
#   stay. Needs install-manifest.sh
#   sourced and the caller's info/success/warning.
uninstall_codex_target() {
    local home prev_manifest="${MANIFEST_PATH:-}" rc=0
    home="$(codex_target_home)"
    if [ ! -f "$home/.install-manifest.json" ]; then
        info "Codex CLI: no install manifest in $home, so nothing of this installer is there to remove."
        return 0
    fi
    info "Removing the Codex CLI adapter from $home"
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_remove_tracked "$home" || rc=1
    MANIFEST_PATH="$prev_manifest"
    if [ -f "$home/hooks.json" ] && grep -qF "$home/hooks/$CODEX_TARGET_ENTRY" "$home/hooks.json" 2> /dev/null; then
        warning "$home/hooks.json still registers $home/hooks/$CODEX_TARGET_ENTRY; remove that PreToolUse group by hand."
    fi
    info "Left in place: $home/config.toml unless it was the unedited template (a hook trust record is an edit), ~/.agents/ and every other tool's files."
    return "$rc"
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
