#!/bin/bash
# clean-install.sh
# Brings the machine back to a clean install of this repository (#1112): backs
# up and removes what the installer wrote for each coding agent (Claude Code
# in ~/.claude, Codex CLI in $CODEX_HOME or ~/.codex) and the shared tree in
# ~/.agents, then runs scripts/install.sh and scripts/verify.sh.
#
# Usage:
#   scripts/clean-install.sh [--tools claude,codex] [--yes] [--dry-run]
#                            [--backup-dir DIR] [--reset-settings]
#                            [installer options]
#
#   --tools LIST      the tools to install (claude, codex); passed to install.sh.
#                     Without it, install.sh takes the tools found on the machine.
#   --yes, -y         do not ask before removing; also passed to install.sh,
#                     which then accepts its defaults
#   --dry-run         print what would be backed up and removed; change nothing
#   --backup-dir DIR  the backup of this run; it must not exist or be empty.
#                     Default: ~/.agents/backups/clean-install-<timestamp>
#   --reset-settings  remove ~/.claude/settings.json as well (after its backup),
#                     so your own keys (model, theme, ...) are not carried over
#   installer options passed to install.sh: --type N, --guard-ask-mode MODE,
#                     --codex, --codex-only. Its environment variables
#                     (INSTALL_TYPE, AGENT_LANGUAGE, CONTENT_LANGUAGE, ...)
#                     reach it as well.
#
# What is removed, for each target that is cleaned (every target whose install
# manifest exists, plus the ones the install selects; the shared tree always):
#   - every file its install manifest tracks, edited or not, and the manifest;
#   - when the target is installed again, every file at a path the installer
#     writes (the path set below), tracked or not;
#   - <path>.claude-config beside any of those paths, .full-suite-active and
#     settings.json.uninstalled[.<timestamp>] of Claude Code;
#   - the directories this leaves empty, never the target's root.
# A target counts as installed only when its install manifest exists, and one
# that is not installed again keeps the files at installer paths that its
# manifest does not track: a tool keeps its own settings at some of those paths
# (Codex CLI: config.toml, AGENTS.md, rules/default.rules), and nothing would
# take their place (#1120).
# ~/.claude/settings.json is backed up and left for the installer, which
# carries your own keys over; --reset-settings removes it too. Each file is
# copied to the backup directory first, under claude/, codex/ or agents/ with
# its path relative to the target; if one copy fails, nothing is removed.
# Nothing outside these lists is touched: sign-in and session data, plugins,
# history, files and skills of your own at other paths.
#
# The path set: install.sh runs once with --type 1 into a scratch HOME (and
# CODEX_HOME) under TMPDIR, and the keys of the manifests it writes there are
# the paths the installer writes. That is the installer's own list, so it
# cannot drift from it. The run is kept from writing anywhere else: a stub
# claude command on PATH (no CLI download), INSTALL_NPM=n (no npm), no
# CLAUDE_MEMORY_REPO_URL (no clone, launchd or systemd), and the scheduler
# directories pointed into the scratch directory as well.
#
# Exit status: the status of verify.sh after an install; 1 when the run stops
# before it (refused, declined, failed backup or removal, failed install); 2
# for a usage error.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    sed -n '8,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

usage_error() {
    printf 'clean-install: %s\n' "$1" >&2
    echo "Run with --help for usage." >&2
    exit 2
}

die() {
    printf 'clean-install: %s\n' "$1" >&2
    exit 1
}

YES=0
DRY_RUN=0
RESET_SETTINGS=0
BACKUP_ARG=""
BACKUP_ARG_SET=0
ARG_TOOLS=""
ARG_TYPE=""
ARG_GUARD=""
LEGACY_CODEX=""
FORWARD=()

while [ $# -gt 0 ]; do
    case "$1" in
        --yes | -y)
            YES=1
            FORWARD+=("$1")
            ;;
        --dry-run) DRY_RUN=1 ;;
        --reset-settings) RESET_SETTINGS=1 ;;
        --backup-dir)
            [ $# -ge 2 ] || usage_error "--backup-dir needs a directory"
            BACKUP_ARG="$2"
            BACKUP_ARG_SET=1
            shift
            ;;
        --backup-dir=*)
            BACKUP_ARG="${1#*=}"
            BACKUP_ARG_SET=1
            ;;
        --tools)
            [ $# -ge 2 ] || usage_error "--tools needs a list, such as claude,codex"
            ARG_TOOLS="$2"
            FORWARD+=(--tools "$2")
            shift
            ;;
        --tools=*)
            ARG_TOOLS="${1#*=}"
            FORWARD+=("$1")
            ;;
        --type)
            [ $# -ge 2 ] || usage_error "--type needs a number from 1 to 5"
            ARG_TYPE="$2"
            FORWARD+=(--type "$2")
            shift
            ;;
        --guard-ask-mode)
            [ $# -ge 2 ] || usage_error "--guard-ask-mode needs ask, resolve or auto"
            ARG_GUARD="$2"
            FORWARD+=(--guard-ask-mode "$2")
            shift
            ;;
        --codex)
            LEGACY_CODEX=y
            FORWARD+=("$1")
            ;;
        --codex-only)
            LEGACY_CODEX=only
            FORWARD+=("$1")
            ;;
        --uninstall | --uninstall=* | --uninstall-memory-sync)
            usage_error "$1 removes without installing again; run scripts/install.sh $1 instead"
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) usage_error "unknown argument '$1'" ;;
    esac
    shift
done

# Every check that can refuse the run comes before the first change, so that
# a value install.sh would reject does not stop it after the removal.
[ "$BACKUP_ARG_SET" = 0 ] || [ -n "$BACKUP_ARG" ] || usage_error "--backup-dir needs a directory"
[ -z "${UNINSTALL_TOOL:-}" ] || usage_error "UNINSTALL_TOOL is set, which makes install.sh uninstall; unset it"
INSTALL_TYPE_VALUE="${INSTALL_TYPE:-$ARG_TYPE}"
case "$INSTALL_TYPE_VALUE" in
    '' | 1 | 2 | 3 | 4 | 5) ;;
    *) usage_error "the install type must be 1 to 5, not '$INSTALL_TYPE_VALUE'" ;;
esac
case "${ARG_GUARD:-${INSTALL_GUARD_ASK_MODE:-}}" in
    '' | ask | resolve | auto) ;;
    *) usage_error "the guard ask mode must be ask, resolve or auto, not '${ARG_GUARD:-${INSTALL_GUARD_ASK_MODE:-}}'" ;;
esac

# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/install-prompts.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/install-manifest.sh"
manifest_available || die "python3 is needed to read the install manifests; nothing was changed."

# The tools install.sh will install, by its own rule (#1083).
resolve_install_tools "${ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${LEGACY_CODEX:-${INSTALL_CODEX:-}}" "$INSTALL_TYPE_VALUE" 2> /dev/null \
    || usage_error "$(resolve_install_tools "${ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${LEGACY_CODEX:-${INSTALL_CODEX:-}}" "$INSTALL_TYPE_VALUE" 2>&1 > /dev/null)"
HAVE_JQ=0
command -v jq > /dev/null 2>&1 && HAVE_JQ=1
if install_tools_has "$INSTALL_TOOLS" codex && [ "$HAVE_JQ" = 0 ]; then
    if [ "$INSTALL_TOOLS_SOURCE" = detected ]; then
        INSTALL_TOOLS="$(normalize_install_tools "${INSTALL_TOOLS%codex}")" || INSTALL_TOOLS=claude
    else
        die "Codex CLI: jq is required by its hook entry and was not found; install jq and run again. Nothing was changed."
    fi
fi

CLAUDE_ROOT="$HOME/.claude"
CODEX_ROOT="${CODEX_HOME:-$HOME/.codex}"
AGENTS_ROOT="$HOME/.agents"
if [ "$HAVE_JQ" = 0 ] && [ -f "$CODEX_ROOT/.install-manifest.json" ]; then
    die "Codex CLI is installed in $CODEX_ROOT, and jq, which the installer needs for it, was not found; install jq and run again. Nothing was changed."
fi

target_root() {
    case "$1" in
        claude) printf '%s\n' "$CLAUDE_ROOT" ;;
        codex) printf '%s\n' "$CODEX_ROOT" ;;
        agents) printf '%s\n' "$AGENTS_ROOT" ;;
    esac
}

target_label() {
    case "$1" in
        claude) echo "Claude Code" ;;
        codex) echo "Codex CLI" ;;
        agents) echo "Shared tree" ;;
    esac
}

WORK="$(manifest_mktemp clean-install -d)" || die "no scratch directory; nothing was changed."
trap 'rm -rf "$WORK"' EXIT

# probe_path_set: runs install.sh into a scratch HOME; see the header.
probe_path_set() {
    local probe="$WORK/probe" tools=claude
    [ "$HAVE_JQ" = 0 ] || tools="claude,codex"
    mkdir -p "$probe/home" "$probe/bin"
    printf '#!/bin/sh\necho "claude (clean-install path probe)"\n' > "$probe/bin/claude"
    chmod +x "$probe/bin/claude"
    echo "Finding the paths the installer writes (a test install into a scratch HOME)..."
    if ! env -u CLAUDE_MEMORY_REPO_URL -u INSTALL_TOOLS -u INSTALL_CODEX -u INSTALL_TYPE \
        -u UNINSTALL_TOOL -u INSTALL_GUARD_ASK_MODE -u PROJECT_DIR -u BOOTSTRAP_FORCE -u MANIFEST_PATH \
        HOME="$probe/home" USERPROFILE="$probe/home" CODEX_HOME="$probe/home/.codex" \
        PATH="$probe/bin:$PATH" LAUNCHD_TARGET_DIR="$probe/launchd" SYSTEMD_USER_DIR="$probe/systemd" \
        AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$SCRIPT_DIR/install.sh" --tools "$tools" --type 1 --yes < /dev/null > "$probe/log" 2>&1; then
        tail -20 "$probe/log" | sed 's/^/    /' >&2
        die "the test install that finds the installer's paths failed (above); nothing was changed."
    fi
    if [ ! -f "$probe/home/.claude/.install-manifest.json" ] || [ ! -f "$probe/home/.agents/.install-manifest.json" ]; then
        die "the test install wrote no manifest, so the installer's paths are unknown; nothing was changed."
    fi
}

# list_target <target> <root> <probe root> <installed again 0|1> [<extra name>...]
#   Prints FOUND <0|1>, then REMOVE <path>, SETTINGS <path> and KEEP <path>
#   <reason> lines (tab-separated), or ERROR <reason>. A path is relative to
#   the root. Only the manifest's keys, the probe's keys, <key>.claude-config
#   beside each and the extra names are looked at: no directory is listed,
#   apart from the root's own entries for settings.json.uninstalled.
list_target() {
    "$_manifest_json_tool" - "$@" << 'PY'
import json, os, re, sys

target, root, probe_root, again = sys.argv[1:5]
extra = sys.argv[5:]
MANIFEST = ".install-manifest.json"


def files_of(path):
    with open(path) as f:
        doc = json.load(f)
    files = doc.get("files", {}) if isinstance(doc, dict) else None
    if not isinstance(files, dict):
        raise ValueError("no files object")
    return list(files)


manifest = os.path.join(root, MANIFEST)
try:
    tracked = files_of(manifest) if os.path.isfile(manifest) else []
except Exception as exc:
    print("ERROR\tthe install manifest cannot be read: {} ({})".format(manifest, exc))
    sys.exit(0)
probe_manifest = os.path.join(probe_root, MANIFEST)
pathset = files_of(probe_manifest) if os.path.isfile(probe_manifest) else []

names = set(tracked) | set(pathset)
names |= {n + ".claude-config" for n in list(names)}
names |= set(extra)
if target == "claude" and os.path.isdir(root):
    for entry in os.listdir(root):
        if re.fullmatch(r"settings\.json\.uninstalled(\.[0-9]{14})?", entry):
            names.add(entry)

# Only the manifest says this repository installed the target: a tool keeps
# its own settings at some of the installer's paths (#1120).
print("FOUND\t{}".format(1 if os.path.isfile(manifest) else 0))
# A target installed again loses every file at an installer path, since the
# installer's version takes its place. One that is not installed again keeps
# a file there that the manifest does not track: nothing would replace it.
untracked = set() if again == "1" else set(pathset) - set(tracked)


def check(name):
    if not name or any(c in name for c in "\t\r\n") or os.path.isabs(name):
        return None, "not a plain relative path: {!r}".format(name)
    norm = os.path.normpath(name)
    if norm in (os.curdir, os.pardir) or norm.startswith(os.pardir + os.sep):
        return None, "outside the target: {!r}".format(name)
    path = os.path.join(root, norm)
    if not os.path.lexists(path):
        return None, None
    # A link below the root may lead out of it; such a path is left alone.
    cur = root
    for part in norm.split(os.sep):
        cur = os.path.join(cur, part)
        if os.path.islink(cur):
            return norm, "a symbolic link in its path"
    if not os.path.isfile(path):
        return norm, "not a file"
    return norm, ""


for name in sorted(names):
    norm, why = check(name)
    if why is None:
        continue
    if why:
        print("KEEP\t{}\t{}".format(norm if norm else "-", why))
    elif name in untracked:
        print("KEEP\t{}\tnot installed by this repository, and the tool is not installed again".format(norm))
    else:
        print("REMOVE\t" + norm)
if target == "claude":
    norm, why = check("settings.json")
    if why == "":
        print("SETTINGS\tsettings.json")
    elif why:
        print("KEEP\tsettings.json\t{}, so it is not backed up".format(why))
if os.path.isfile(manifest) and not os.path.islink(manifest):
    print("REMOVE\t" + MANIFEST)
PY
}

probe_path_set

# Which targets are cleaned, and the lists. Order: claude, codex, agents.
: > "$WORK/remove.list"
: > "$WORK/backup.list"
: > "$WORK/keep.list"
CLEANED=""
SETTINGS_FILE=""
SETTINGS_DROPPED=0
for t in claude codex agents; do
    root="$(target_root "$t")"
    selected=0
    case "$t" in
        claude | codex) install_tools_has "$INSTALL_TOOLS" "$t" && selected=1 ;;
        agents) selected=1 ;;
    esac
    extra=()
    [ "$t" != claude ] || extra=(.full-suite-active)
    list_target "$t" "$root" "$WORK/probe/home/.$t" "$selected" ${extra[@]+"${extra[@]}"} > "$WORK/$t.out" \
        || die "the files of $(target_label "$t") could not be listed; nothing was changed."
    if grep -q '^ERROR' "$WORK/$t.out"; then
        die "$(grep '^ERROR' "$WORK/$t.out" | cut -f2-); nothing was changed."
    fi
    found="$(awk -F'\t' '$1 == "FOUND" { print $2 }' "$WORK/$t.out")"
    eval "FOUND_$t=\"\$found\" SELECTED_$t=\$selected"
    if [ "$found" = 1 ] || [ "$selected" = 1 ]; then
        CLEANED="${CLEANED:+$CLEANED }$t"
        awk -F'\t' -v t="$t" '$1 == "REMOVE" { print t "\t" $2 }' "$WORK/$t.out" >> "$WORK/remove.list"
        awk -F'\t' -v t="$t" '$1 == "KEEP" { print t "\t" $2 "\t" $3 }' "$WORK/$t.out" >> "$WORK/keep.list"
        if grep -q '^SETTINGS' "$WORK/$t.out"; then
            SETTINGS_FILE="$root/settings.json"
            # Claude Code cleaned but not installed again: settings.json would
            # register the hooks just removed, so it goes too (as
            # uninstall_claude_global moves it aside).
            [ "$selected" = 1 ] || SETTINGS_DROPPED=1
            if [ "$RESET_SETTINGS" = 1 ] || [ "$selected" = 0 ]; then
                printf '%s\tsettings.json\n' "$t" >> "$WORK/remove.list"
            else
                printf '%s\tsettings.json\n' "$t" >> "$WORK/backup.list"
            fi
        fi
    fi
done
cat "$WORK/remove.list" >> "$WORK/backup.list"

# The backup directory, checked before anything is changed.
if [ "$BACKUP_ARG_SET" = 1 ]; then
    BACKUP="$BACKUP_ARG"
    case "$BACKUP" in /*) ;; *) BACKUP="$PWD/$BACKUP" ;; esac
    if [ -e "$BACKUP" ] && { [ ! -d "$BACKUP" ] || [ -n "$(ls -A "$BACKUP" 2> /dev/null)" ]; }; then
        die "--backup-dir $BACKUP exists and is not an empty directory; nothing was changed."
    fi
else
    BACKUP="$AGENTS_ROOT/backups/clean-install-$(date +%Y%m%d-%H%M%S)"
    [ ! -e "$BACKUP" ] || BACKUP="$BACKUP-$$"
fi

N_REMOVE="$(wc -l < "$WORK/remove.list" | tr -d ' ')"
N_BACKUP="$(wc -l < "$WORK/backup.list" | tr -d ' ')"

echo ""
echo "Clean install"
if [ "$INSTALL_TOOLS_SOURCE" = detected ]; then
    echo "  Tools to install: $INSTALL_TOOLS (found on this machine; choose with --tools claude,codex)"
else
    echo "  Tools to install: $INSTALL_TOOLS"
fi
for t in claude codex agents; do
    root="$(target_root "$t")"
    eval "found=\$FOUND_$t selected=\$SELECTED_$t"
    case " $CLEANED " in
        *" $t "*)
            if [ "$selected" = 1 ]; then
                state="cleaned and installed again"
            else
                state="cleaned and NOT installed again (not in the tool selection)"
            fi
            ;;
        *) state="nothing installed, left alone" ;;
    esac
    [ "$found" = 1 ] && found=yes || found=no
    printf '  %-12s %s  installed: %s  -> %s\n' "$(target_label "$t")" "$root" "$found" "$state"
done
echo ""
echo "Files to back up and remove ($N_REMOVE):"
while IFS=$'\t' read -r t key; do
    printf '  %s/%s\n' "$(target_root "$t")" "$key"
done < "$WORK/remove.list"
[ "$N_REMOVE" != 0 ] || echo "  (none)"
if [ "$SETTINGS_DROPPED" = 1 ]; then
    echo ""
    echo "$SETTINGS_FILE is removed too: Claude Code is not installed again, and it registers the hooks removed above."
elif [ -n "$SETTINGS_FILE" ] && [ "$RESET_SETTINGS" = 0 ]; then
    echo ""
    echo "Backed up and left for the installer, which carries your own keys over:"
    echo "  $SETTINGS_FILE (--reset-settings removes it as well)"
fi
if [ -s "$WORK/keep.list" ]; then
    echo ""
    echo "Left in place:"
    while IFS=$'\t' read -r t key why; do
        printf '  %s/%s (%s)\n' "$(target_root "$t")" "$key" "$why"
    done < "$WORK/keep.list"
fi
for t in claude codex; do
    eval "found=\$FOUND_$t selected=\$SELECTED_$t"
    if [ "$found" = 1 ] && [ "$selected" = 0 ]; then
        echo ""
        echo "WARNING: $(target_label "$t") is installed but not in the tool selection: the files this repository"
        echo "  installed for it are removed and not installed again. Add $t to --tools to keep it."
    fi
done
echo ""
if [ "$N_BACKUP" != 0 ]; then
    echo "Backup directory: $BACKUP"
fi
echo "Then: scripts/install.sh${FORWARD[*]+ ${FORWARD[*]}}, and scripts/verify.sh"

if [ "$DRY_RUN" = 1 ]; then
    echo ""
    echo "Dry run: nothing was changed."
    exit 0
fi

if [ "$YES" != 1 ]; then
    if [ ! -t 0 ]; then
        die "there is no terminal to ask on and --yes was not given; nothing was changed."
    fi
    answer=""
    read -r -p "Back up and remove these files, then install? [y/N] " answer || answer=""
    case "$answer" in
        y | Y | yes | YES) ;;
        *) die "not confirmed; nothing was changed." ;;
    esac
fi

# Back up everything first; one failed copy stops the run before any removal.
if [ "$N_BACKUP" != 0 ]; then
    mkdir -p "$BACKUP" || die "the backup directory $BACKUP could not be created; nothing was removed."
    while IFS=$'\t' read -r t key; do
        src="$(target_root "$t")/$key"
        dst="$BACKUP/$t/$key"
        if ! mkdir -p "$(dirname "$dst")" || ! cp -p "$src" "$dst" || ! cmp -s "$src" "$dst"; then
            die "the backup of $src failed; nothing was removed. The partial backup is in $BACKUP."
        fi
    done < "$WORK/backup.list"
    echo "Backed up $N_BACKUP file(s) to $BACKUP"
fi

# Remove, with the directories this leaves empty (never the target's root).
removed=0
while IFS=$'\t' read -r t key; do
    root="$(target_root "$t")"
    if ! rm -f -- "$root/$key"; then
        die "$root/$key could not be removed after $removed removal(s); the installer was not run. Every file is in $BACKUP."
    fi
    removed=$((removed + 1))
    dir="$(dirname "$root/$key")"
    while [ "$dir" != "$root" ]; do
        case "$dir" in "$root"/*) ;; *) break ;; esac
        rmdir -- "$dir" 2> /dev/null || break
        dir="$(dirname "$dir")"
    done
done < "$WORK/remove.list"
echo "Removed $removed file(s)."

echo ""
echo "Running scripts/install.sh${FORWARD[*]+ ${FORWARD[*]}}"
rc=0
bash "$SCRIPT_DIR/install.sh" ${FORWARD[@]+"${FORWARD[@]}"} || rc=$?
if [ "$rc" != 0 ]; then
    [ "$N_BACKUP" = 0 ] || echo "The files removed are in $BACKUP." >&2
    die "install.sh failed (exit $rc)."
fi

echo ""
echo "Running scripts/verify.sh"
rc=0
bash "$SCRIPT_DIR/verify.sh" || rc=$?

echo ""
if [ "$N_BACKUP" != 0 ]; then
    echo "Clean install done. The previous files are in $BACKUP"
    echo "  (claude/, codex/, agents/ hold paths relative to ~/.claude, the Codex home and ~/.agents)."
    echo "  To put one back: cp -p \"$BACKUP/claude/<path>\" \"$CLAUDE_ROOT/<path>\""
else
    echo "Clean install done. There was nothing to back up."
fi
if install_tools_has "$INSTALL_TOOLS" codex; then
    echo "Codex CLI: config.toml and hooks.json were written new, so trust the hook again: start codex,"
    echo "  open /hooks and trust the PreToolUse hook."
fi
exit "$rc"
