#!/bin/bash
# shared-skills.sh
# The skills every coding agent can use (#1080). Sourced by
# scripts/lib/shared-instructions.sh, which installs them with the rest of the
# shared tree.
#
#   core/skills/<name>/  ->  ~/.agents/skills/<name>/           global skills
#   core/skills/<name>/  ->  <project>/.agents/skills/<name>/   project skills
#
# Codex reads both places directly (X1 in docs/design/tool-neutral-layout.md).
# Claude Code does not read .agents/skills (check 7), so it keeps its own
# copies with the same bytes: global/skills/_internal/<name>/ and
# project/.claude/skills/<name>/, written by tools/gen_skills.py and installed
# by the installers as before. Where gen_skills.py puts the Claude Code copy
# of a shared skill is its scope: a skill with a copy under
# project/.claude/skills/ is a project skill, one with a copy under
# global/skills/_internal/ a global skill.
#
# Needs install-manifest.sh sourced, MANIFEST_PATH set by the caller, and the
# caller's success.

# shared_skill_names <repo> <global|project>
#   Prints the names of the shared skills of the scope, one per line.
shared_skill_names() {
    local repo="$1" claude_copy dir name
    case "$2" in
        global) claude_copy="$repo/global/skills/_internal" ;;
        project) claude_copy="$repo/project/.claude/skills" ;;
        *) echo "shared skills: unknown scope '$2'" >&2; return 1 ;;
    esac
    [ -d "$repo/core/skills" ] || return 0
    for dir in "$repo/core/skills"/*/; do
        [ -f "${dir}SKILL.md" ] || continue
        name="$(basename "$dir")"
        [ -f "$claude_copy/$name/SKILL.md" ] && printf '%s\n' "$name"
    done
    return 0
}

# install_shared_skills <repo> <global|project> <dest dir> <manifest key prefix> <label>
#   Copies the shared skills of the scope through the caller's manifest: a
#   missing file is written, an unedited earlier copy is updated, a local edit
#   is kept. A checkout without core/skills/ installs nothing.
install_shared_skills() {
    local repo="$1" scope="$2" dest="$3" prefix="$4" label="$5" name names count=0
    [ -d "$repo/core/skills" ] || return 0
    names="$(shared_skill_names "$repo" "$scope")" || return 1
    for name in $names; do
        manifest_copy_tree "$repo/core/skills/$name" "$dest/$name" "$prefix/$name"
        count=$((count + 1))
    done
    success "$label installed ($count shared skills)"
}
