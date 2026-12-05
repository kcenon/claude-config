#!/bin/bash
# shared-instructions.sh
# The always-on instructions every coding agent reads, from one source (#1079).
# Sourced, not run, by scripts/install.sh, bootstrap.sh, scripts/init-project.sh
# and scripts/lib/codex-target.sh.
#
#   core/instructions/global.md.tmpl   rendered to ~/.agents/instructions.md,
#                                      which ~/.claude/CLAUDE.md imports, and
#                                      copied by the Codex target to
#                                      ~/.codex/AGENTS.md
#   core/instructions/project.md.tmpl  rendered to a project's AGENTS.md,
#                                      which the project CLAUDE.md imports
#   core/rules/                        copied beside each of the two, to
#                                      ~/.agents/rules/ and .agents/rules/
#                                      (shared-rules.sh, #1082)
#   core/skills/                       the global skills to ~/.agents/skills/,
#                                      the project skills to .agents/skills/
#                                      (shared-skills.sh, #1080)
#
# The render is render_policy_tmpl of install-prompts.sh: the content-language
# phrase of the chosen policy. The conversation language stays with the Claude
# adapter (~/.claude/conversation-language.md, .claude/rules/core/communication.md).
#
# Needs install-manifest.sh sourced and the caller's info/success/warning.

# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/install-prompts.sh"
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/shared-rules.sh"
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/shared-skills.sh"

# Codex stops adding instruction files at 32 KiB by default (X8 in
# docs/design/tool-neutral-layout.md).
SHARED_INSTRUCTIONS_CODEX_LIMIT=32768

shared_instructions_home() {
    printf '%s\n' "$HOME/.agents"
}

# shared_instructions_render <repo> <global|project> <dest>
#   Renders the shared text for the policy in CONTENT_LANGUAGE (english when
#   unset). Returns 1 when the template is missing.
shared_instructions_render() {
    local tmpl="$1/core/instructions/$2.md.tmpl"
    if [ ! -f "$tmpl" ]; then
        echo "shared instructions: template missing: $tmpl" >&2
        return 1
    fi
    render_policy_tmpl "$tmpl" "$3"
}

# install_shared_instructions <repo>
#   Installs ~/.agents/instructions.md, ~/.agents/rules/ and ~/.agents/skills/
#   under their own manifest, ~/.agents/.install-manifest.json. A local edit is kept, as for
#   every other installed file; an unedited file the source no longer has is
#   removed. Returns 1 with a reason on stderr when it cannot.
install_shared_instructions() {
    local repo="$1" home tmp prev_manifest="${MANIFEST_PATH:-}" prev_keys=() rc=0 edited
    home="$(shared_instructions_home)"
    mkdir -p "$home" || return 1
    tmp="$(manifest_mktemp shared-instructions)" || return 1
    if ! shared_instructions_render "$repo" global "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    [ "${#MANIFEST_MANAGED_KEYS[@]}" -eq 0 ] || prev_keys=("${MANIFEST_MANAGED_KEYS[@]}")
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_reset_managed_keys
    if manifest_copy_file "$tmp" "$home/instructions.md" "instructions.md"; then
        chmod 644 "$home/instructions.md"
        success "~/.agents/instructions.md installed (shared instructions, policy phrase: $(get_policy_phrase))"
    else
        info "~/.agents/instructions.md local changes preserved"
    fi
    install_shared_rules "$repo" "$home/rules" "rules" "~/.agents/rules/"
    install_shared_skills "$repo" global "$home/skills" "skills" "~/.agents/skills/"
    # Every key of this manifest is managed above, so the prune removes only
    # files an earlier install wrote and this one does not. That holds for
    # every tool selection (#1083): each one installs the whole shared tree
    # through this function, and no adapter writes under ~/.agents.
    manifest_prune_tracked "$home"
    # A file edited since the last install was kept above; say which (#1083).
    edited="$(manifest_edited_keys "$home")"
    if [ -n "$edited" ]; then
        warning "~/.agents: kept $(printf '%s\n' "$edited" | wc -l | tr -d ' ') locally edited file(s); verify reports them as DIFF:"
        printf '%s\n' "$edited" | sed 's/^/    ~\/.agents\//'
    fi
    [ -f "$home/instructions.md" ] || rc=1
    rm -f "$tmp"
    MANIFEST_PATH="$prev_manifest"
    MANIFEST_MANAGED_KEYS=()
    [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")
    return "$rc"
}

# shared_instructions_imports_agents <CLAUDE.md>
#   True when the file holds the line @AGENTS.md. Claude Code reads a
#   project's AGENTS.md by itself only when no CLAUDE.md exists (C6), so a
#   CLAUDE.md without this line hides the shared project rules from it.
shared_instructions_imports_agents() {
    [ -f "$1" ] && tr -d '\r' < "$1" | grep -qx '@AGENTS.md'
}

# install_project_agents_md <repo> <project dir>
#   Installs the project's AGENTS.md through the project manifest the caller
#   set in MANIFEST_PATH: a missing file is written, an unedited earlier copy
#   is updated, a file the user wrote or edited is kept. The rule files its
#   routing table names go to .agents/rules/ the same way, and the shared
#   project skills to .agents/skills/. Then warns when the
#   project's CLAUDE.md does not import it.
install_project_agents_md() {
    local repo="$1" dir="$2" tmp
    tmp="$(manifest_mktemp project-agents)" || return 1
    if ! shared_instructions_render "$repo" project "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if manifest_copy_file "$tmp" "$dir/AGENTS.md" "AGENTS.md"; then
        chmod 644 "$dir/AGENTS.md"
        success "AGENTS.md installed (shared project rules, policy phrase: $(get_policy_phrase))"
    else
        info "AGENTS.md local changes preserved"
    fi
    rm -f "$tmp"
    install_shared_rules "$repo" "$dir/.agents/rules" ".agents/rules" ".agents/rules/"
    install_shared_skills "$repo" project "$dir/.agents/skills" ".agents/skills" ".agents/skills/"
    shared_instructions_warn_import "$dir"
}

# shared_instructions_warn_import <project dir>
shared_instructions_warn_import() {
    if [ -f "$1/CLAUDE.md" ] && ! shared_instructions_imports_agents "$1/CLAUDE.md"; then
        warning "CLAUDE.md does not import AGENTS.md, so Claude Code does not read the shared project rules."
        echo "  Add this line to $1/CLAUDE.md: @AGENTS.md"
    fi
}
