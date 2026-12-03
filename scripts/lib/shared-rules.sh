#!/bin/bash
# shared-rules.sh
# The rules and reference documents every coding agent reads on demand
# (#1082). Sourced by scripts/lib/shared-instructions.sh: the instructions name
# these files in their "Rules Read on Demand" table, so each install of the
# instructions installs the files beside them.
#
#   core/rules/  ->  ~/.agents/rules/            with ~/.agents/instructions.md
#   core/rules/  ->  <project>/.agents/rules/    with the project's AGENTS.md
#
# Claude Code keeps its own copies with the same bytes: project/.claude/rules/
# and project/.claude/reference/, written by tools/gen_rules.py and installed
# by the installers as before, so Claude Code still loads a rule by its
# paths: frontmatter.
#
# Needs install-manifest.sh sourced, MANIFEST_PATH set by the caller, and the
# caller's success.

# install_shared_rules <repo> <dest dir> <manifest key prefix> <label>
#   Copies core/rules/ through the caller's manifest: a missing file is
#   written, an unedited earlier copy is updated, a local edit is kept. A
#   checkout without core/rules/ installs nothing.
install_shared_rules() {
    local src="$1/core/rules" dest="$2" prefix="$3" label="$4"
    [ -d "$src" ] || return 0
    manifest_copy_tree "$src" "$dest" "$prefix"
    success "$label installed (rules and reference documents read on demand)"
}
