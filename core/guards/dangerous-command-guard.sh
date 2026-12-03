#!/bin/bash
# dangerous-command-guard.sh (core guard)
# Denies irreversible shell operations and asks before destructive local ones.
# Input: a shell command string and the directory it runs in; no hook payload.
# Verdict: allow, block (deny) or ask, with a reason (#1077).
#
# Two ways to use this file:
#   Library: define the four verdict functions, source this file, then call
#     dcg_check <command> <cwd>. It ends in exactly one call of
#       deny_response <reason>       block
#       ask_response <reason> [<remedy>]
#                                    ask
#       allow_response               allow
#       allow_with_context <note>    allow, with a note for the model
#     and none of them may return. The Claude Code entry
#     adapters/claude/hooks/dangerous-command-guard.sh defines them to answer
#     in Claude Code's JSON and to write the decision log.
#   CLI: bash dangerous-command-guard.sh <command> [<cwd>]
#     exit 0 allow (a note, if any, on stdout), exit 2 block, exit 3 ask. The
#     reason of a block or an ask is on stderr and never empty. An ask with a
#     remedy has the remedy on stdout. Any other end, a missing argument among
#     them, becomes exit 2 with a reason. <cwd> defaults to the current
#     directory. The CLI writes no decision log.
#
# Remedy (#1094): an ask whose concern the caller can remove by itself carries
# a second text, the steps that remove it (dcg_remedy). After those steps the
# same command is allowed by the rules below, or a safer command they allow
# replaces it. An ask of several sub-commands has a remedy only when each of
# its asks has one. The guard does not decide what a tool does with the remedy;
# the Claude Code entry uses it in the opt-in mode CLAUDE_GUARD_ASK_MODE=resolve.
# The code was written for set -euo pipefail; the Claude entry and the CLI
# both run it so.
#
# Decision tiers (issue #964):
#   deny  - irreversible AND reaching beyond the working tree or shared state:
#           recursive rm of /, a top-level directory, a home directory, ~ or
#           $HOME, by its spelling or by the path it resolves to (#1027); a
#           fetch piped to an interpreter; chmod 777 / setuid; IFS
#           obfuscation; a direct push to main/master/develop (ported from
#           push-target-guard); gh repo delete; gh api DELETE on
#           repos/<owner>/<repo> itself.
#   ask   - irreversible but scoped to the working tree, or rewriting or
#           deleting a shared ref: git reset --hard, git checkout -- <path> /
#           . / -f, git switch -f / --force / --discard-changes and git
#           restore without --staged (only when the work tree has changes),
#           git clean -f, git stash drop|clear, git push --force
#           / -f / +<ref> (not --force-with-lease), git push --delete / -d /
#           <remote> :<ref>, recursive rm of ., .., *, .*, .git, a path that
#           resolves outside the repository or any other absolute path, find
#           -delete / -exec rm, gh <group> delete|delete-asset, and every
#           other gh api DELETE.
#   allow - everything else; recoverable through the reflog, the remote or
#           VCS history. A recursive rm below a session temp root
#           (/tmp/claude-<uid>, $TMPDIR, the macOS per-user temp directory)
#           is allowed when the path it resolves to stays below it too.
#
# Inspectability: the payload of `bash|sh|zsh|dash|ksh|fish -c '...'` and of
# `eval ...` is tokenized and inspected with the same rules, up to
# MAX_PAYLOAD_DEPTH nested levels. A payload that cannot be inspected
# (unbalanced quotes, a bare variable expansion, nesting past the bound) is
# denied (fail-closed). `source <file>` and `. <file>` are allowed; a fetch
# fed to eval/source (`eval "$(curl ...)"`) is still remote execution. The text
# a shell reads as commands on standard input is a payload too (#1029): a
# here-string, or what an echo or printf before it writes (`echo '...' | bash`).
# Text that cannot be known statically (`echo "$CMD" | bash`) asks.
# Outside a payload, a command head that is a variable (`$X`, `${X}`,
# `${X:-word}`) is resolved from an earlier assignment of the same command
# (`X=value`, or through export, declare, local, readonly or typeset; unset
# forgets it), else from its default word. `$SHELL` and `$BASH` are inspected
# as a shell. Any other unresolved head, and a `$(...)` or backtick head at any
# depth, asks when its arguments would make rm deny or ask, or when the operand
# of a flag ending in c would make a shell deny or ask.
# The real command of a sub-command is found first (#991): shell grammar goes
# (`if`, `then`, `do`, `!`, `{`, `(`, a case pattern, a function head), then
# leading assignments and redirections, then known wrappers with their own flags
# (sudo, env, command, nice, nohup, time, timeout, xargs, ...). `command -v` is a
# lookup. rm through xargs, parallel or find -exec always asks. A fetch piped to
# a shell through a wrapper or `$SHELL` denies; to any other unresolved head it
# asks. `for` and `select` keep their words as data. A wrapper this list does not
# know, `ssh host '...'` and an interpreter's own body are not inspected.
# Input longer than DCG_TOKENIZER_MAX_BYTES is not tokenized: a regex scan of
# the text, with continuations joined and quoted prose blanked, denies the
# deny-tier shapes and asks on any keyword of an ask arm, on a git push with no
# refspec, or on an unresolved command name with a recursive flag.
#
# Side effects:
#   The work tree checks run `git status` / `git rev-parse` only after a
#   command has matched an arm, never on every call.

# Nesting bound for `bash -c` / `eval` payload scanning. A wrapper found at
# this depth is denied instead of scanned.
MAX_PAYLOAD_DEPTH=3

# coarse_has <text> <ERE>: succeeds when a line of <text> matches. grep -c
# reads all of its input, unlike grep -q, so the writer never meets a closed
# pipe under pipefail.
coarse_has() {
    local n
    n=$(printf '%s\n' "$1" | LC_ALL=C grep -cE -- "$2" 2>/dev/null) || true
    [ "${n:-0}" -gt 0 ]
}

# The line that separates an ask reason from its remedy in what inspect_command
# prints: a newline and an ASCII record separator. Only the last one counts.
DCG_RS=$'\n\036'

# dcg_remedy <reason>: sets DCG_REMEDY to the remedy of one ask reason, or to
# "" when the ask has none (#1094). The reasons are the ones this file writes;
# dangerous-command-guard.ps1 holds the same table. An ask without a remedy is
# one whose concern no step of the caller removes: a recursive rm of ., .., a
# glob, .git, the repository top level or an absolute path outside the temp
# roots; git stash drop/clear; git push --delete; gh deletes.
dcg_remedy() {
    DCG_REMEDY=""
    case "$1" in
        "Input of "*" bytes exceeds the tokenizer budget"*)
            DCG_REMEDY="Run the commands as separate, shorter Bash calls, each below the tokenizer budget, so that each is inspected in full. Long data can go to a file through the Write tool; do not move the commands themselves into a script and run it, because a script is not inspected."
            ;;
        "git "*" discards uncommitted changes, and the work tree at "*"; they cannot be recovered afterwards. Confirm to proceed, or commit or stash them first.")
            DCG_REMEDY="Save the changes first with git stash push --include-untracked (or commit them) in that work tree, then run the same command again: on a clean work tree it is allowed, and git stash list keeps the changes recoverable."
            ;;
        "git "*" discards uncommitted changes, and the work tree it targets cannot be determined statically. Confirm to proceed.")
            DCG_REMEDY="Name the work tree with a literal path, as git -C <path> or after cd <path>, with no variable or substitution and without --git-dir or --work-tree, then run the command again so that the work tree can be checked."
            ;;
        "git clean -f permanently deletes untracked files, which git history cannot restore. Confirm to proceed, or preview with git clean -n.")
            DCG_REMEDY="List what it would delete with git clean -n and the same other flags. Then set those files aside with git stash push --include-untracked (add --all when the command has -x), which keeps them recoverable, or delete the listed paths by name with rm."
            ;;
        "git push --force overwrites remote history that other clones may depend on; prefer --force-with-lease. Confirm to proceed.")
            DCG_REMEDY="Push with --force-with-lease instead of --force, -f or a + refspec, to the same remote and branch: it refuses to overwrite remote commits this clone has not seen."
            ;;
        "find -delete removes every match permanently. Confirm to proceed, or run the same find with -print first.")
            DCG_REMEDY="Run the same find without -delete to list the matches, check them, then remove them by name with rm."
            ;;
        "rm through xargs, parallel or find -exec removes every input permanently. Confirm to proceed, or list the inputs first.")
            DCG_REMEDY="Run the command that produces the inputs on its own to list them, check them, then remove them by name with rm."
            ;;
        "The command name comes from "*)
            DCG_REMEDY="Find out what the command name stands for (for example with echo or command -v), then run the command again with the name written literally, so that it can be inspected."
            ;;
        "A download reaches a command name that cannot be resolved ("*)
            DCG_REMEDY="Write the receiving command name literally instead of a variable or substitution, so that it can be inspected; a download piped to a shell or an interpreter stays refused."
            ;;
        "The text that "*" reads as commands on standard input holds an expansion, an escape or a printf format that cannot be inspected statically. Confirm to proceed.")
            DCG_REMEDY="Run those commands directly, or pass them as literal text (bash -c '<commands>'), instead of through an expansion, an escape or a printf format, so that they can be inspected."
            ;;
    esac
    return 0
}

# coarse_ask <what>: the ask decision of the coarse scan.
coarse_ask() {
    local reason="Input of ${#CMD} bytes exceeds the tokenizer budget (${DCG_TOKENIZER_MAX_BYTES} bytes) and contains $1, so it was not inspected in full. Confirm to proceed."
    dcg_remedy "$reason"
    ask_response "$reason" "$DCG_REMEDY"
}

# coarse_prepare <text>: the text the coarse regexes read (#981). Joins `\`
# continuations (awk: a sed N loop is quadratic), then blanks quoted spans that
# hold whitespace, so that quoted prose does not read as a command. A span with
# no whitespace is an argument and stays (`git push "origin" "main"`).
#
# A line keeps its spans when one of them may run: it holds a substitution, a
# shell wrapper word, a flag ending in c before a quote, a pipe into a shell
# (`echo '...' | bash`, also behind a wrapper, as $SHELL, or in a subshell or a
# group: `| (bash)`, `| { bash; }`, #1034) or a shell word
# right before a here-string (`bash<<<'...'`, #1029). Spans never cross a
# line. A line that leaves a quote open ends the blanking for good: the state of
# the lines after it is unknown, and what looks like a span between two
# multi-line strings is code. The alternatives of each regex are mutually
# exclusive on purpose: POSIX ERE picks the longest match, not the first.
coarse_prepare() {
    local q="'" d='"' b='\\'
    local keep="${b}.|${q}[^${q}[:space:]]*${q}|${d}([^${d}${b}[:space:]]|${b}.)*${d}"
    local blank="${q}[^${q}]*[[:space:]][^${q}]*${q}|${d}([^${d}${b}]|${b}.)*[[:space:]]([^${d}${b}]|${b}.)*${d}"
    local spans="${b}.|${q}[^${q}]*${q}|${d}([^${d}${b}]|${b}.)*${d}"
    local shells="(bash|sh|zsh|dash|ksh|fish)"
    local wrap="((sudo|doas|env|exec|nohup|command|time)[[:space:]]+(-[^[:space:]]+[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*)?"
    local piped="[|][[:space:]]*([({][[:space:]]*)*${wrap}(${d}?[\$][{]?(SHELL|BASH)[}]?${d}?|([^[:space:]]*\\/)?${shells})([[:space:];&|)]|\$)"
    local run="[\$][(]|\`|(^|[^[:alnum:]_.-])(bash|sh|zsh|dash|ksh|fish|eval)([[:space:]]|<<<)|[[:space:]]-[[:alpha:]]*c[[:space:]]+[${d}${q}]"
    # The pipe test runs only on a line with a pipe: on a line without one it
    # would still cost a tenth of the scan of 1 MB.
    printf '%s\n' "$1" \
        | LC_ALL=C awk '{ if (sub(/\\$/, "")) printf "%s ", $0; else print }' \
        | LC_ALL=C sed -E "
h
s/${spans}//g
/[${d}${q}]/{
g
:raw
n
braw
}
g
/${run}/b
/[|]/{
/${piped}/b
}
s/(${keep})|${blank}/\\1/g
"
}

# coarse_scan: the deny and ask tiers for input over the tokenizer budget
# (#971). The regexes are line based; a sub-command is the run of text up to
# the next ; & | or newline. Any keyword of an ask arm asks, because the
# arm's own conditions (a dirty work tree, a path outside the repository)
# were not evaluated.
coarse_scan() {
    # A command word start, one sub-command's text, a space, a quote, and the
    # end of a word.
    local W='(^|[^[:alnum:]_.-])' G='[^;&|]*' S='[[:space:]]' Q="[\"']"
    local E="([[:space:]\"';&|)]|\$)"
    local git="${W}git${S}(${G}${S})?"
    local rec="(-[[:alpha:]]*[rR][[:alpha:]]*|--recursive)"
    local rm="${W}rm${S}(${G}${S})?"
    local rmr="${rm}${rec}"
    local home="(~|[\$]HOME|[\$][{]HOME[}])"
    # The absolute paths of the deny tier (#1027): the root, a top-level
    # directory, /private/<dir>, and a home directory. A deeper path asks
    # through the rm -r arm below; the coarse scan resolves no path.
    local seg="[^/[:space:]\"';&|)]+"
    local denied="(${home}/*|/+((private|Users|home)/+${seg}/*|${seg}/*)?)${Q}?"
    # `git`, its global options as in inspect_git, and `push`: only those or an
    # expansion may come between them, so `git stash push` is not a push.
    local pushed="${W}git(${S}+((-C|-c|--git-dir|--work-tree|--namespace|--super-prefix)${S}+[^[:space:]]+|-[^[:space:]]*|${Q}?[\$][^[:space:]]*))*${S}+push"

    # A command name that cannot be resolved may be rm, as on the tokenized path
    # (#991). It holds no command word, and it must not pre-empt a deny below.
    local unresolved=0
    if coarse_has "$COARSE_TEXT" "(^|[;&|(])${S}*${Q}?[\$][^[:space:]]*${S}+(${G}${S})?${rec}${E}"; then
        unresolved=1
    fi

    # Cheap prefilter: none of the command words, nothing else to scan.
    if ! coarse_has "$COARSE_TEXT" '(rm|git|gh|find)'; then
        [ "$unresolved" = 0 ] || coarse_ask "a command name that cannot be resolved, with a recursive flag"
        return 0
    fi

    # A recursive flag and a denied target, in either order.
    if coarse_has "$COARSE_TEXT" "${rmr}${S}(${G}${S})?${Q}?${denied}${E}" \
        || coarse_has "$COARSE_TEXT" "${rm}${Q}?${denied}${S}(${G}${S})?${rec}${E}"; then
        deny_response "Dangerous recursive delete of the root, a top-level directory or a home directory blocked for safety"
    fi

    # One git push per line, cut at a redirection or a comment, without the
    # dry runs: those update nothing (push-target-guard, #782).
    local push
    push=$(printf '%s\n' "$COARSE_TEXT" | LC_ALL=C grep -oE -- "${pushed}(${S}${G}|[)\"']|\$)" 2>/dev/null) || true
    push=$(printf '%s\n' "$push" | LC_ALL=C sed -E \
        -e "s/${S}+([0-9]*[<>]|#).*\$//" \
        -e "/${S}${Q}?(--dry-run|-[[:alpha:]]*n[[:alpha:]]*)${E}/d" \
        -e "s/[)\"']+${S}*\$//") || true

    if coarse_has "$push" "${pushed}${S}(${G}[[:space:]:+\"'])?(refs/heads/)?(main|master|develop)${E}"; then
        deny_response "Direct push to a protected branch (main, master or develop) is blocked by branching policy. Open a PR into 'develop' (feature/fix branches) or use the /release skill (develop -> main)."
    fi
    if coarse_has "$COARSE_TEXT" "${W}gh${S}(${G}${S})?repo${S}+delete${E}"; then
        deny_response "gh repo delete deletes a repository irreversibly. Blocked."
    fi
    local api
    api=$(printf '%s\n' "$COARSE_TEXT" | LC_ALL=C grep -oE -- "${W}gh${S}(${G}${S})?api${S}${G}" 2>/dev/null) || true
    api=$(printf '%s\n' "$api" | LC_ALL=C grep -E -- "(-X|--method)(${S}*|=)${Q}?[Dd][Ee][Ll][Ee][Tt][Ee]${E}" 2>/dev/null) || true
    if [ -n "$api" ] && coarse_has "$api" "(^|${S})${Q}?(https?://[^/[:space:]]+/)?(api/v3/)?/*repos/[^/[:space:]]+/[^/[:space:]?\"']+/*([?][^[:space:]]*)?${Q}?${E}"; then
        deny_response "gh api DELETE on repos/<owner>/<repo> deletes the repository itself, irreversibly. Blocked."
    fi

    [ "$unresolved" = 0 ] || coarse_ask "a command name that cannot be resolved, with a recursive flag"

    if coarse_has "$push" "${pushed}${S}(${G}${S})?${Q}?(--force|--delete|-[[:alpha:]]*[fd][[:alpha:]]*|[+:][^[:space:]]+)${E}"; then
        coarse_ask "git push --force / --delete / +<ref> / :<ref>"
    fi
    # No refspec: at most one word after the flags, or a last word that names
    # the current branch. The tokenized path resolves those; this one cannot.
    local flag="((-o|--push-option|--repo|--receive-pack|--exec)${S}+[^[:space:]]+|-[^[:space:]]*)"
    if coarse_has "$push" "${pushed}(${S}+${flag})*(${S}+[^-[:space:]][^[:space:]]*)?(${S}+${flag})*${S}*\$" \
        || coarse_has "$push" "${S}${Q}?(HEAD|@)${S}*\$"; then
        coarse_ask "git push without a refspec (the target is not known)"
    fi

    local -a labels=() res=()
    labels+=("git reset --hard")
    res+=("${git}reset${S}(${G}${S})?--hard${E}")
    labels+=("git checkout -f / --force / -- / .")
    res+=("${git}checkout${S}(${G}${S})?(-f|--force|--|[.]/?)${E}")
    labels+=("git restore")
    res+=("${git}restore${E}")
    labels+=("git switch -f / --force / --discard-changes")
    res+=("${git}switch${S}(${G}${S})?(-f|--force|--discard-changes)${E}")
    labels+=("git clean -")
    res+=("${git}clean${S}+-")
    labels+=("git stash drop / clear")
    res+=("${git}stash${S}+(drop|clear)${E}")
    labels+=("rm -r")
    res+=("${rmr}${E}")
    labels+=("find -delete / -exec rm")
    res+=("${W}find${S}${G}${S}(-delete|-(exec|execdir|ok|okdir)${S}+([^[:space:]]*/)?rm)${E}")
    labels+=("gh <group> delete")
    res+=("${W}gh${S}(${G}${S})?[[:alnum:]-]+${S}+delete(-asset)?${E}")
    labels+=("gh api ... DELETE")
    res+=("${W}gh${S}(${G}${S})?api${S}${G}[Dd][Ee][Ll][Ee][Tt][Ee]")

    local all="" i
    for ((i = 0; i < ${#res[@]}; i++)); do
        all="${all:+$all|}(${res[$i]})"
    done
    coarse_has "$COARSE_TEXT" "$all" || return 0
    for ((i = 0; i < ${#res[@]}; i++)); do
        if coarse_has "$COARSE_TEXT" "${res[$i]}"; then
            coarse_ask "${labels[$i]}"
        fi
    done
}

# --- Tokenizer-based inspection ----------------------------------------------
# Strategy: split the command into sub-commands (respecting quotes and
# substitutions), tokenize each into argv, and check argv[0] (and selected
# argv[1..]) for dangerous patterns. This closes the first-match short-circuit
# bypass where `git status && rm -rf $HOOME` was allowed.
#
# Scope of the rewrite (Issue #476): replace regex-on-string with structural
# inspection at the sub-command level. Strings that merely *contain* dangerous
# text inside quotes (e.g. `echo "rm -rf /"`) are no longer flagged because
# they are argv[N>=1] and not an actual command head.
#
# Inspector protocol: every inspect_* function prints a reason and returns
# 0 (allow), 1 (deny) or 2 (ask). Any deny wins; asks are collected across
# sub-commands so that a later deny still takes precedence.
# -----------------------------------------------------------------------------

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"
# Installed as ~/.claude/hooks/guards/, the library keeps its place in
# ~/.claude/hooks/lib/ (#1077).
[ -f "$LIB_DIR/tokenize-shell.sh" ] || LIB_DIR="${LIB_DIR%/*}/../lib"
# shellcheck source=lib/tokenize-shell.sh
. "$LIB_DIR/tokenize-shell.sh"

# Current payload nesting depth (0 = the command itself) and the directory
# the current sub-command runs in. A `cd` sub-command moves EFF_CWD for the
# sub-commands after it; an empty EFF_CWD means "cannot be known statically".
SCAN_DEPTH=0
# dcg_check sets EFF_CWD to the directory it is given.
EFF_CWD=""

# Variables assigned by earlier sub-commands (`X=value`, `export X=value`,
# `declare X=value`, ...), as parallel arrays because bash 3.2 has no
# associative arrays. A name whose value cannot be known statically is removed
# (#971).
VAR_NAMES=()
VAR_VALUES=()

# 1 while inspecting a command that runs once per input (xargs, find -exec).
EACH_INPUT=0

# The word real_words puts after the last one, which strip_compound_syntax reads
# as the end of the command.
RW_END=$'\001dcg-end'

# one_word_subshell: whether `(word)` at tokens[0] is a subshell rather than the
# pattern of a case arm (#1034). Only closers and redirections may follow a
# subshell (`(bash) 2>&1 )`); a case pattern is followed by its command
# (`(a) ls`), and `(bash) arg` is a syntax error in bash and zsh.
one_word_subshell() {
    local k=1 n=${#tokens[@]} w
    while [ "$k" -lt "$n" ]; do
        w="${tokens[$k]}"
        [ "$w" != "$RW_END" ] || return 0
        case "$w" in
            *[!\)]*) ;;
            *) k=$((k + 1)); continue ;;
        esac
        redir_word "$w"
        [ -n "$REDIR" ] || return 1
        k=$((k + 1 + REDIR_NEXT))
    done
    return 0
}

# strip_compound_syntax: drop the shell grammar around a simple command from the
# caller's array `tokens`: reserved words, grouping, a function head, a case
# pattern, and the `)` that closes a subshell. `for x in a; do rm -rf ~; done`
# reaches the inspectors as `rm -rf ~`, and a one-word subshell `(bash)` as
# `bash`. `for` and `select` stay, because their words are data.
# SUBSHELL_OPENS and SUBSHELL_CLOSES count the parentheses, so that a `cd`
# inside a subshell ends with it.
strip_compound_syntax() {
    SUBSHELL_OPENS=0
    SUBSHELL_CLOSES=0
    local t opens closes
    while [ ${#tokens[@]} -gt 0 ]; do
        t="${tokens[0]}"
        case "$t" in
            '$'*) break ;;
            if|then|elif|else|while|until|do|'!'|'{'|coproc)
                tokens=("${tokens[@]:1}")
                ;;
            time)
                # The keyword form; `time make` and `time -o f make` are for
                # strip_wrappers, like /usr/bin/time.
                case "${tokens[1]:-}" in
                    -p) tokens=("${tokens[@]:2}") ;;
                    '{'|'!'|'('*) tokens=("${tokens[@]:1}") ;;
                    *) break ;;
                esac
                ;;
            function)
                tokens=("${tokens[@]:2}")
                [ "${tokens[0]:-}" != '()' ] || tokens=("${tokens[@]:1}")
                ;;
            case)
                [ "${tokens[2]:-}" = in ] || break
                tokens=("${tokens[@]:3}")
                ;;
            *'()')
                # `name()`, or the placeholder of a substitution.
                tokens=("${tokens[@]:1}")
                ;;
            '('*')')
                if one_word_subshell; then
                    SUBSHELL_OPENS=$((SUBSHELL_OPENS + 1))
                    SUBSHELL_CLOSES=$((SUBSHELL_CLOSES + 1))
                    t="${t#(}"
                    tokens[0]="${t%)}"
                else
                    # `(pattern)` of a case arm.
                    tokens=("${tokens[@]:1}")
                fi
                ;;
            '('*)
                SUBSHELL_OPENS=$((SUBSHELL_OPENS + 1))
                t="${t#(}"
                if [ -n "$t" ]; then tokens[0]="$t"; else tokens=("${tokens[@]:1}"); fi
                ;;
            *')')
                # A case pattern. A lone last word is the end of a subshell,
                # which the loop below handles.
                [ ${#tokens[@]} -gt 1 ] || break
                tokens=("${tokens[@]:1}")
                ;;
            *)
                # `name () {`
                [ "${tokens[1]:-}" = '()' ] || break
                tokens=("${tokens[@]:2}")
                ;;
        esac
    done
    while [ ${#tokens[@]} -gt 0 ]; do
        t="${tokens[${#tokens[@]}-1]}"
        case "$t" in
            *')') ;;
            *) break ;;
        esac
        # A balanced word is no closer: `$()`, `name()`, `(a)`.
        opens="${t//[!(]/}"
        closes="${t//[!)]/}"
        [ ${#closes} -gt ${#opens} ] || break
        SUBSHELL_CLOSES=$((SUBSHELL_CLOSES + 1))
        t="${t%)}"
        if [ -n "$t" ]; then
            tokens[${#tokens[@]}-1]="$t"
        else
            tokens=("${tokens[@]:0:${#tokens[@]}-1}")
        fi
    done
    return 0
}

# is_assignment_word <word>: NAME=value, NAME+=value or NAME[i]=value. IFS does
# not count, so that inspect_argv sees it and refuses it.
is_assignment_word() {
    local name="${1%%=*}"
    [ "$name" != "$1" ] || return 1
    name="${name%+}"
    name="${name%%\[*}"
    case "$name" in
        ''|[0-9]*|*[!A-Za-z0-9_]*|IFS) return 1 ;;
    esac
    return 0
}

# skip_wrapper_flags <value flags>: drop the leading flags of the caller's array
# `tokens`. <value flags> lists, between spaces, the flags that take the next
# word as a value. A short cluster reads like getopt: `-nu root` takes root for
# -u, and `-uroot` holds its own value.
skip_wrapper_flags() {
    local values="$1" t c i
    while [ ${#tokens[@]} -gt 0 ]; do
        t="${tokens[0]}"
        case "$t" in
            --)
                tokens=("${tokens[@]:1}")
                return 0
                ;;
            --*=*|-)
                tokens=("${tokens[@]:1}")
                ;;
            --*)
                tokens=("${tokens[@]:1}")
                case "$values" in
                    *" $t "*) [ ${#tokens[@]} -eq 0 ] || tokens=("${tokens[@]:1}") ;;
                esac
                ;;
            -*)
                tokens=("${tokens[@]:1}")
                for ((i = 1; i < ${#t}; i++)); do
                    c="${t:$i:1}"
                    case "$values" in
                        *" -$c "*)
                            if [ "$i" -eq $((${#t} - 1)) ] && [ ${#tokens[@]} -gt 0 ]; then
                                tokens=("${tokens[@]:1}")
                            fi
                            break
                            ;;
                    esac
                done
                ;;
            *) return 0 ;;
        esac
    done
    return 0
}

# strip_wrappers: drop what stands in front of the real command in the caller's
# array `tokens`: assignments, redirections, and known wrappers with their own
# flags, in any number and order. `sudo -u root env X=1 rm -rf ~` reaches the
# inspectors as `rm -rf ~`. Only the words in front go, so it is safe to run this
# twice. Each round drops a word, so it ends. xargs and parallel run the command
# once per input, which EACH_INPUT records. watch and env -S run a string, so it
# becomes a shell payload.
strip_wrappers() {
    local t
    while [ ${#tokens[@]} -gt 0 ]; do
        t="${tokens[0]}"
        if is_assignment_word "$t"; then
            tokens=("${tokens[@]:1}")
            continue
        fi
        # A redirection whose target is the next word takes two words, so that
        # `>& f rm -rf ~` and `<< EOF rm -rf ~` reach the inspectors as rm
        # (#1033). `>&-` holds its target.
        case "${t#[0-9]}" in
            '<'|'>'|'>>'|'<<<'|'<&'|'>&'|'>|'|'<>'|'<<'|'<<-')
                tokens=("${tokens[@]:2}")
                continue
                ;;
        esac
        case "$t" in
            '&>'|'&>>')
                tokens=("${tokens[@]:2}")
                continue
                ;;
            '<'*|'>'*|[0-9]'<'*|[0-9]'>'*|'&>'*)
                tokens=("${tokens[@]:1}")
                continue
                ;;
        esac
        case "${t##*/}" in
            sudo|doas)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -u -g -h -p -C -r -t -T -U -D -R --user --group --host --prompt --close-from --role --type --command-timeout --other-user --chdir --chroot "
                ;;
            env)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -u -C --unset --chdir "
                # `env -S 'rm -rf ~'`: a command name holds no space.
                case "${tokens[0]:-}" in
                    *' '*) tokens=(sh -c "${tokens[*]}") ;;
                esac
                ;;
            command)
                # `command -v rm` only looks the name up.
                for t in "${tokens[@]:1}"; do
                    case "$t" in
                        -*[vV]*) return 0 ;;
                        -*) ;;
                        *) break ;;
                    esac
                done
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " "
                ;;
            builtin|nohup|chronic|unbuffer|setsid)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " "
                ;;
            nice)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -n --adjustment "
                ;;
            ionice)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -c -n -p --class --classdata --pid "
                ;;
            time)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -o -f --output --format "
                ;;
            stdbuf)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -i -o -e --input --output --error "
                ;;
            exec)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -a "
                ;;
            timeout|gtimeout)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -k -s --kill-after --signal "
                # The duration.
                [ ${#tokens[@]} -eq 0 ] || tokens=("${tokens[@]:1}")
                ;;
            caffeinate)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -t -w "
                ;;
            xargs)
                EACH_INPUT=1
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -I -L -n -P -s -E -d -a --replace --max-lines --max-args --max-procs --max-chars --eof --delimiter --arg-file "
                ;;
            parallel)
                EACH_INPUT=1
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -j -P -a -S --jobs --arg-file --sshlogin --delay --timeout "
                ;;
            watch)
                tokens=("${tokens[@]:1}")
                skip_wrapper_flags " -n --interval "
                [ ${#tokens[@]} -eq 0 ] || tokens=(sh -c "${tokens[*]}")
                ;;
            *) return 0 ;;
        esac
    done
    return 0
}

# --- Path and work tree helpers ----------------------------------------------

# resolve_dir <base> <path>: print the directory <path> names when it runs
# from <base>; print nothing when that cannot be known statically (a
# variable, a substitution, a glob, `cd -`, or an unknown base).
resolve_dir() {
    local base="$1" p="$2"
    case "$p" in
        ''|-|*'$'*|*'`'*|*'*'*|*'?'*) return 0 ;;
        \~) printf '%s\n' "$HOME"; return 0 ;;
        \~/*) printf '%s\n' "$HOME/${p#\~/}"; return 0 ;;
        /*) printf '%s\n' "$p"; return 0 ;;
    esac
    [ -n "$base" ] || return 0
    printf '%s\n' "$base/$p"
}

# normalize_rel <path>: lexically normalize a relative path. Prints "" for
# the starting directory itself and keeps leading ".." segments, so
# "a/../.." prints "..".
normalize_rel() {
    local path="$1" seg out=""
    local -a stack=()
    local IFS='/'
    set -f
    for seg in $path; do
        case "$seg" in
            ''|.) ;;
            ..)
                if [ ${#stack[@]} -gt 0 ] && [ "${stack[${#stack[@]}-1]}" != ".." ]; then
                    stack=("${stack[@]:0:${#stack[@]}-1}")
                else
                    stack+=("..")
                fi
                ;;
            *) stack+=("$seg") ;;
        esac
    done
    set +f
    for seg in ${stack[@]+"${stack[@]}"}; do
        out="${out:+$out/}$seg"
    done
    printf '%s\n' "$out"
}

# is_dir_or_ancestor <normalized-rel-path>: succeeds for "" (the directory
# itself) and for paths made only of ".." segments (one of its ancestors).
is_dir_or_ancestor() {
    [ -z "$1" ] || [[ "$1" =~ ^\.\.(/\.\.)*$ ]]
}

# normalize_abs <absolute-path>: lexically normalize an absolute path; ".."
# stops at the root. Prints "/" for the root itself.
normalize_abs() {
    local n
    n=$(normalize_rel "$1")
    while :; do
        case "$n" in
            ..) n="" ;;
            ../*) n="${n#../}" ;;
            *) break ;;
        esac
    done
    printf '/%s\n' "$n"
}

# physical_path <absolute-path>: the path rm reaches, with every symbolic link
# resolved; fails when the path does not exist. rm removes a link itself, so
# the last component is resolved only when a slash, "." or ".." ends the path.
physical_path() {
    local p="$1" base dir
    case "$p" in
        */|*/.|*/..)
            (CDPATH='' cd -P "$p" 2>/dev/null && pwd -P)
            return
            ;;
    esac
    base="${p##*/}"
    dir="${p%/*}"
    dir=$(CDPATH='' cd -P "${dir:-/}" 2>/dev/null && pwd -P) || return 1
    [ -e "$dir/$base" ] || [ -L "$dir/$base" ] || return 1
    printf '%s/%s\n' "${dir%/}" "$base"
}

# abs_deny_kind <normalized-absolute-path>: prints what the path is when a
# recursive delete of it is denied: the root, a top-level directory (on macOS
# also /private/<dir>, which /tmp, /var and /etc point to), a home directory,
# or a parent of $HOME.
abs_deny_kind() {
    local p="$1" home=""
    [ -z "${HOME:-}" ] || home=$(normalize_abs "$HOME")
    case "$p" in
        /) echo "the root directory"; return 0 ;;
        /private/*/*|/Users/*/*|/home/*/*) ;;
        /private/*) echo "a top-level directory"; return 0 ;;
        /Users/*|/home/*) echo "a home directory"; return 0 ;;
        /*/*) ;;
        *) echo "a top-level directory"; return 0 ;;
    esac
    if [ -n "$home" ]; then
        if [ "$p" = "$home" ]; then echo "a home directory"; return 0; fi
        case "$home/" in "$p/"*) echo "a parent of the home directory"; return 0 ;; esac
    fi
    return 1
}

# TEMP_ROOTS: the session temp roots, a path below which may be removed
# recursively (#1027). Each root is listed lexically and resolved. A root that
# is itself in the deny tier, such as TMPDIR=/tmp, is left out.
TEMP_ROOTS=()
TEMP_ROOTS_SET=0
add_temp_root() {
    local r
    case "$1" in /*) ;; *) return 0 ;; esac
    r=$(normalize_abs "$1")
    ! abs_deny_kind "$r" >/dev/null || return 0
    TEMP_ROOTS+=("$r")
    r=$(physical_path "$r/") || return 0
    TEMP_ROOTS+=("$r")
}
temp_roots() {
    [ "$TEMP_ROOTS_SET" = 0 ] || return 0
    TEMP_ROOTS_SET=1
    add_temp_root "/tmp/claude-${UID:-}"
    add_temp_root "/private/tmp/claude-${UID:-}"
    add_temp_root "${TMPDIR:-}"
    case "${OSTYPE:-}" in
        darwin*) add_temp_root "$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || true)" ;;
    esac
}

# under_temp_root <absolute-path>: succeeds when the path lies strictly below
# a session temp root.
under_temp_root() {
    local r
    temp_roots
    for r in ${TEMP_ROOTS[@]+"${TEMP_ROOTS[@]}"}; do
        case "$1" in "$r"/?*) return 0 ;; esac
    done
    return 1
}

# inspect_abs_target <target> <absolute-path>: the decision on a recursive
# delete of an absolute path (#1027). Deny for the deny tier, by its spelling
# or by the path it resolves to; allow below a session temp root, when the
# resolved path stays there too; ask for anything else.
inspect_abs_target() {
    local t="$1" lex real="" kind shown
    lex=$(normalize_abs "$2")
    real=$(physical_path "$2") || real=""
    for shown in "$lex" "$real"; do
        [ -n "$shown" ] || continue
        if kind=$(abs_deny_kind "$shown"); then
            if [ "$t" = "$shown" ]; then
                echo "Dangerous recursive delete of ${kind} blocked for safety: '${t}'"
            else
                echo "Dangerous recursive delete of ${kind} blocked for safety: '${t}' is '${shown}'"
            fi
            return 1
        fi
    done
    if under_temp_root "$lex" && { [ -z "$real" ] || under_temp_root "$real"; }; then
        return 0
    fi
    echo "Recursive delete of '${t}' cannot be undone, and the path is not inside a session temp directory. Confirm to proceed."
    return 2
}

# worktree_state <dir>: prints dirty, clean or norepo; unknown when <dir>
# is empty or missing, so that the caller asks rather than guesses.
worktree_state() {
    local dir="$1" out
    if [ -z "$dir" ] || [ ! -d "$dir" ]; then
        echo unknown
        return 0
    fi
    if ! out=$(git -C "$dir" --no-optional-locks status --porcelain 2>/dev/null); then
        echo norepo
        return 0
    fi
    if [ -n "$out" ]; then echo dirty; else echo clean; fi
}

# ask_if_dirty <dir> <what>: ask when the work tree at <dir> has changes or
# cannot be located. Allow on a clean tree, and outside a repository, where
# git itself refuses the command.
ask_if_dirty() {
    local dir="$1" what="$2"
    case "$(worktree_state "$dir")" in
        dirty)
            echo "${what}, and the work tree at ${dir} has some; they cannot be recovered afterwards. Confirm to proceed, or commit or stash them first."
            return 2
            ;;
        unknown)
            echo "${what}, and the work tree it targets cannot be determined statically. Confirm to proceed."
            return 2
            ;;
    esac
    return 0
}

# --- Command inspectors --------------------------------------------------------

inspect_rm() {
    shift
    local has_recursive=0 end_opts=0 t
    local -a targets=()
    for t in "$@"; do
        if [ "$end_opts" = 0 ]; then
            case "$t" in
                --) end_opts=1; continue ;;
                --recursive) has_recursive=1; continue ;;
                --*) continue ;;
                -*)
                    case "$t" in *[rR]*) has_recursive=1 ;; esac
                    continue
                    ;;
            esac
        fi
        targets+=("$t")
    done
    [ "$has_recursive" = 1 ] || return 0

    # An absolute path, or one through ~ or $HOME (#1027): deny the root, a
    # top-level directory and a home directory; allow a path below a session
    # temp root; ask for any other. A deny of any target wins over an ask.
    local abs rc reason asked=""
    for t in ${targets[@]+"${targets[@]}"}; do
        case "$t" in
            \~|\$HOME|\$\{HOME\})
                echo "Dangerous recursive delete of the home directory blocked for safety: '${t}'"
                return 1
                ;;
            \~/*|\$HOME/*|\$\{HOME\}/*)
                if [ -z "${HOME:-}" ]; then
                    echo "Dangerous recursive delete of the home directory blocked for safety: '${t}'"
                    return 1
                fi
                abs="$HOME/${t#*/}"
                ;;
            /*) abs="$t" ;;
            *) continue ;;
        esac
        [ "$TEMP_ROOTS_SET" = 1 ] || temp_roots
        rc=0
        reason=$(inspect_abs_target "$t" "$abs") || rc=$?
        case "$rc" in
            0) ;;
            2) [ -n "$asked" ] || asked="$reason" ;;
            *)
                echo "$reason"
                return 1
                ;;
        esac
    done
    if [ -n "$asked" ]; then
        echo "$asked"
        return 2
    fi

    # Ask: the current directory, a parent, a glob over either, .git, or a
    # path that resolves outside the repository work tree. Outside a work
    # tree only the literal targets apply.
    local n base parent glob info prefix="" repo="unchecked"
    for t in ${targets[@]+"${targets[@]}"}; do
        case "$t" in
            *'$'*|*'`'*|'~'*|/*) continue ;;   # not resolvable, or absolute
        esac
        n=$(normalize_rel "$t")
        base="${n##*/}"
        parent=""
        case "$n" in */*) parent="${n%/*}" ;; esac
        glob=0
        case "$base" in '*'|'.*') glob=1 ;; esac
        if is_dir_or_ancestor "$n" || [ "$base" = ".git" ] \
            || { [ "$glob" = 1 ] && is_dir_or_ancestor "$parent"; }; then
            echo "Recursive delete of '${t}' (the current directory, a parent, a glob over one of them, or .git) cannot be undone. Confirm to proceed."
            return 2
        fi
        if [ "$repo" = "unchecked" ]; then
            repo="no"
            if [ -n "$EFF_CWD" ] && [ -d "$EFF_CWD" ]; then
                info=$(git -C "$EFF_CWD" rev-parse --is-inside-work-tree --show-prefix 2>/dev/null) || info=""
                case "$info" in
                    true*)
                        repo="yes"
                        prefix="${info#true}"
                        prefix="${prefix#$'\n'}"
                        ;;
                esac
            fi
        fi
        [ "$repo" = "yes" ] || continue
        n=$(normalize_rel "${prefix}${t}")
        if [ -z "$n" ] || [ "${n%%/*}" = ".." ]; then
            echo "Recursive delete of '${t}' reaches the repository top level or outside the work tree and cannot be undone. Confirm to proceed."
            return 2
        fi
    done
    return 0
}

inspect_chmod() {
    shift
    local t
    for t in "$@"; do
        # Numeric forms: 777, 0777, and any 4-digit setuid/setgid/sticky.
        if [[ "$t" =~ ^0?777$ ]]; then
            echo "Dangerous permission change (777/a+rwx) blocked for security"
            return 1
        fi
        if [[ "$t" =~ ^[246][0-9][0-9][0-9]$ ]]; then
            echo "Dangerous permission change (setuid/setgid bit) blocked for security"
            return 1
        fi
        # Symbolic forms.
        case "$t" in
            a+rwx|*+rwx)
                echo "Dangerous permission change (777/a+rwx) blocked for security"
                return 1
                ;;
            u+s|g+s|*+s)
                echo "Dangerous permission change (setuid/setgid bit) blocked for security"
                return 1
                ;;
        esac
    done
    return 0
}

inspect_find() {
    shift
    local t i=0 rc reason
    local -a args=("$@") exec_argv
    while [ "$i" -lt "${#args[@]}" ]; do
        t="${args[$i]}"
        i=$((i + 1))
        case "$t" in
            -delete)
                echo "find -delete removes every match permanently. Confirm to proceed, or run the same find with -print first."
                return 2
                ;;
            -exec|-execdir|-ok|-okdir)
                exec_argv=()
                while [ "$i" -lt "${#args[@]}" ]; do
                    t="${args[$i]}"
                    i=$((i + 1))
                    case "$t" in
                        ';'|'+') break ;;
                    esac
                    exec_argv+=("$t")
                done
                rc=0
                reason=$(EACH_INPUT=1 inspect_argv ${exec_argv[@]+"${exec_argv[@]}"}) || rc=$?
                if [ "$rc" != 0 ]; then
                    echo "$reason"
                    return "$rc"
                fi
                ;;
        esac
    done
    return 0
}

is_protected_branch() {
    case "$1" in
        main|master|develop) return 0 ;;
    esac
    return 1
}

# push_default_target <dir>: the branch a refspec-less `git push` updates:
# the current branch's upstream, else the current branch (push-target-guard).
push_default_target() {
    local dir="$1" up
    [ -n "$dir" ] && [ -d "$dir" ] || return 0
    up=$(git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)
    if [ -n "$up" ]; then
        printf '%s\n' "${up#*/}"
    else
        git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null || true
    fi
}

git_push() {
    local dir="$1"
    shift
    local t force=0 delete=0 dry=0 skip_value=0
    local -a pos=()
    for t in "$@"; do
        if [ "$skip_value" = 1 ]; then
            skip_value=0
            continue
        fi
        case "$t" in
            --force) force=1 ;;
            --delete) delete=1 ;;
            --dry-run) dry=1 ;;
            --repo|--push-option|--receive-pack|--exec|-o) skip_value=1 ;;
            --*) ;;   # includes --force-with-lease and --force-if-includes
            -*)
                case "$t" in *f*) force=1 ;; esac
                case "$t" in *d*) delete=1 ;; esac
                case "$t" in *n*) dry=1 ;; esac
                ;;
            *) pos+=("$t") ;;
        esac
    done
    # A dry run updates nothing (push-target-guard, #782).
    [ "$dry" = 0 ] || return 0

    local -a dsts=()
    local spec dst
    if [ ${#pos[@]} -le 1 ]; then
        dst=$(push_default_target "$dir")
        [ -z "$dst" ] || dsts+=("$dst")
    else
        for spec in "${pos[@]:1}"; do
            case "$spec" in +*) force=1; spec="${spec#+}" ;; esac
            case "$spec" in :*) delete=1 ;; esac
            dst="${spec##*:}"
            if [ "$dst" = "HEAD" ] && [ -n "$dir" ] && [ -d "$dir" ]; then
                dst=$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
            fi
            dsts+=("$dst")
        done
    fi

    for dst in ${dsts[@]+"${dsts[@]}"}; do
        dst="${dst#refs/heads/}"
        if is_protected_branch "$dst"; then
            echo "Direct push to protected branch '${dst}' is blocked by branching policy. Open a PR into 'develop' (feature/fix branches) or use the /release skill (develop -> main). If you must, push from a work branch instead."
            return 1
        fi
    done

    local reason=""
    if [ "$force" = 1 ]; then
        reason="git push --force overwrites remote history that other clones may depend on; prefer --force-with-lease"
    fi
    if [ "$delete" = 1 ]; then
        reason="${reason:+$reason; }git push --delete (or <remote> :<ref>) deletes a remote ref"
    fi
    if [ -n "$reason" ]; then
        echo "${reason}. Confirm to proceed."
        return 2
    fi
    return 0
}

inspect_git() {
    shift
    local dir="$EFF_CWD"
    # Global options before the subcommand. -C moves the directory the
    # work tree checks run in; an explicit --git-dir/--work-tree makes the
    # target unknowable, which ask_if_dirty treats as "ask".
    while [ $# -gt 0 ]; do
        case "$1" in
            -C)
                [ $# -ge 2 ] || return 0
                dir=$(resolve_dir "$dir" "$2")
                shift 2
                ;;
            --git-dir|--work-tree)
                dir=""
                [ $# -ge 2 ] || return 0
                shift 2
                ;;
            --git-dir=*|--work-tree=*) dir=""; shift ;;
            -c|--namespace|--super-prefix)
                [ $# -ge 2 ] || return 0
                shift 2
                ;;
            -*) shift ;;
            *) break ;;
        esac
    done
    [ $# -gt 0 ] || return 0
    local sub="$1"
    shift
    local t
    case "$sub" in
        reset)
            for t in "$@"; do
                if [ "$t" = "--hard" ]; then
                    ask_if_dirty "$dir" "git reset --hard discards uncommitted changes"
                    return $?
                fi
            done
            ;;
        checkout)
            local i=0
            for t in "$@"; do
                i=$((i + 1))
                case "$t" in
                    -f|--force|.|./)
                        ask_if_dirty "$dir" "git checkout ${t} discards uncommitted changes"
                        return $?
                        ;;
                    --)
                        if [ "$i" -lt $# ]; then
                            ask_if_dirty "$dir" "git checkout -- <path> discards uncommitted changes"
                            return $?
                        fi
                        ;;
                esac
            done
            ;;
        switch)
            # -C / --force-create only moves a branch ref, which the reflog
            # keeps; -m merges the local changes instead of dropping them.
            for t in "$@"; do
                case "$t" in
                    -f|--force|--discard-changes)
                        ask_if_dirty "$dir" "git switch ${t} discards uncommitted changes"
                        return $?
                        ;;
                esac
            done
            ;;
        restore)
            local staged=0 worktree=0
            for t in "$@"; do
                case "$t" in
                    --staged) staged=1 ;;
                    --worktree) worktree=1 ;;
                    --*) ;;
                    -*)
                        case "$t" in *S*) staged=1 ;; esac
                        case "$t" in *W*) worktree=1 ;; esac
                        ;;
                esac
            done
            if [ "$staged" = 1 ] && [ "$worktree" = 0 ]; then
                return 0
            fi
            ask_if_dirty "$dir" "git restore without --staged discards uncommitted changes"
            return $?
            ;;
        clean)
            local force=0 dry=0
            for t in "$@"; do
                case "$t" in
                    --force) force=1 ;;
                    --dry-run) dry=1 ;;
                    --*) ;;
                    -*)
                        case "$t" in *f*) force=1 ;; esac
                        case "$t" in *n*) dry=1 ;; esac
                        ;;
                esac
            done
            if [ "$force" = 1 ] && [ "$dry" = 0 ]; then
                echo "git clean -f permanently deletes untracked files, which git history cannot restore. Confirm to proceed, or preview with git clean -n."
                return 2
            fi
            ;;
        stash)
            for t in "$@"; do
                case "$t" in
                    -*) continue ;;
                    drop|clear)
                        echo "git stash ${t} permanently discards stashed changes. Confirm to proceed."
                        return 2
                        ;;
                    *) return 0 ;;
                esac
            done
            ;;
        push)
            git_push "$dir" "$@"
            return $?
            ;;
    esac
    return 0
}

inspect_gh() {
    shift
    local -a pos=()
    local t method="" expect=""
    for t in "$@"; do
        if [ -n "$expect" ]; then
            [ "$expect" != "method" ] || method="$t"
            expect=""
            continue
        fi
        case "$t" in
            -X|--method) expect="method" ;;
            --method=*) method="${t#--method=}" ;;
            -X*) method="${t#-X}" ;;
            -R|--repo|-H|--header|-f|-F|--field|--raw-field|--input|-q|--jq|-t|--template|--hostname|-p|--preview|--cache)
                expect="value"
                ;;
            -*) ;;
            *) pos+=("$t") ;;
        esac
    done
    local group="${pos[0]:-}" verb="${pos[1]:-}"

    if [ "$group" = "api" ]; then
        case "$method" in
            [Dd][Ee][Ll][Ee][Tt][Ee]) ;;
            *) return 0 ;;
        esac
        local ep="$verb"
        ep=$(printf '%s' "$ep" | sed -E 's#^https?://[^/]+/##; s#^api/v3/##; s#^/+##; s#[?].*$##; s#/+$##')
        if [[ "$ep" =~ ^repos/[^/]+/[^/]+$ ]]; then
            echo "gh api DELETE on ${ep} deletes the repository itself, irreversibly. Blocked."
            return 1
        fi
        echo "gh api DELETE ${ep} irreversibly deletes a GitHub resource. Confirm to proceed."
        return 2
    fi

    if [ "$group" = "repo" ] && [ "$verb" = "delete" ]; then
        echo "gh repo delete deletes a repository irreversibly. Blocked."
        return 1
    fi
    case "$verb" in
        delete|delete-asset)
            echo "gh ${group} ${verb} irreversibly deletes a GitHub resource. Confirm to proceed."
            return 2
            ;;
    esac
    return 0
}

# quotes_balanced <text>: fails when a quote (single, double or $'...')
# is left open, i.e. the text cannot be tokenized reliably.
quotes_balanced() {
    local s="$1" q="" ch next i
    local len=${#s}
    for ((i = 0; i < len; i++)); do
        ch="${s:$i:1}"
        next="${s:$((i + 1)):1}"
        case "$q" in
            "'")
                [ "$ch" != "'" ] || q=""
                ;;
            '"'|"\$'")
                if [ "$ch" = '\' ]; then
                    i=$((i + 1))
                elif [ "$q" = '"' ] && [ "$ch" = '"' ]; then
                    q=""
                elif [ "$q" != '"' ] && [ "$ch" = "'" ]; then
                    q=""
                fi
                ;;
            *)
                if [ "$ch" = '\' ]; then
                    i=$((i + 1))
                elif [ "$ch" = '$' ] && [ "$next" = "'" ]; then
                    q="\$'"
                    i=$((i + 1))
                elif [ "$ch" = "'" ] || [ "$ch" = '"' ]; then
                    q="$ch"
                fi
                ;;
        esac
    done
    [ -z "$q" ]
}

# inspect_payload <label> <text>: run the full inspection on the text a
# shell wrapper evaluates. Fails closed when the text cannot be inspected.
inspect_payload() {
    local label="$1" payload="$2"
    if [ "$SCAN_DEPTH" -ge "$MAX_PAYLOAD_DEPTH" ]; then
        echo "Inline shell payload (${label}) nested deeper than ${MAX_PAYLOAD_DEPTH} levels blocked: not statically inspectable"
        return 1
    fi
    if ! quotes_balanced "$payload"; then
        echo "Inline shell payload (${label}) has unbalanced quotes and cannot be inspected; blocked (fail-closed)"
        return 1
    fi
    SCAN_DEPTH=$((SCAN_DEPTH + 1))
    local out rc=0
    out=$(inspect_command "$payload") || rc=$?
    if [ -n "$out" ]; then
        echo "$out"
    fi
    return "$rc"
}

inspect_eval() {
    shift
    [ $# -gt 0 ] || return 0
    local payload="$1" t
    shift
    for t in "$@"; do
        payload="$payload $t"
    done
    inspect_payload "eval" "$payload"
}

inspect_inline_shell() {
    local sh="$1"
    shift
    local t has_c=0 skip=0
    for t in "$@"; do
        if [ "$skip" = 1 ]; then
            skip=0
            continue
        fi
        case "$t" in
            -o|+o|-O|+O|--rcfile|--init-file) skip=1 ;;
            --) ;;
            --*) ;;
            -*) case "$t" in *c*) has_c=1 ;; esac ;;
            +*) ;;
            *)
                # The first operand is the -c payload, or a script file.
                if [ "$has_c" = 1 ]; then
                    inspect_payload "${sh} -c" "$t"
                    return $?
                fi
                return 0
                ;;
        esac
    done
    return 0
}

# Inspect one sub-command's argv tokens with the protocol above.
inspect_argv() {
    local -a tokens=("$@")
    [ ${#tokens[@]} -eq 0 ] && return 0

    strip_wrappers
    [ ${#tokens[@]} -eq 0 ] && return 0

    local cmd0="${tokens[0]}"

    # A command run with a rebound IFS is trying to fool the parser through
    # field splitting. `while IFS= read -r line` only reads a line verbatim.
    case "$cmd0" in
        IFS=*|IFS+=*)
            case "${tokens[1]:-}" in
                read|readarray|mapfile) return 0 ;;
            esac
            echo "Suspicious IFS reassignment in command scope"
            return 1
            ;;
    esac

    # An unquoted `$(...)/rm` arrives as `$()` and `/rm`: the path is the head.
    if [ "$cmd0" = '$()' ]; then
        case "${tokens[1]:-}" in
            /*)
                tokens=("${tokens[@]:1}")
                cmd0="${tokens[0]}"
                ;;
        esac
    fi

    # A path after an expansion (`$X/bin/rm`, `"$(...)/rm"`) leaves a plain
    # basename, which is matched below. Anything else is no command name:
    # `${X:-/bin/rm}` would read as `rm}`.
    local base="${cmd0##*/}"
    case "$cmd0" in
        '$('*|'`'*)
            # The substituted command was split out and inspected on its own,
            # but the outer arguments were not.
            case "$base" in
                *'$'*|*'`'*)
                    inspect_unresolved_head '$(...)' "${tokens[@]:1}"
                    return $?
                    ;;
            esac
            ;;
        '$'*)
            # Inside a payload, a command head that is a parameter expansion
            # runs text this guard cannot see (`bash -c "$X"`, `eval "$X"`).
            # Fail closed, as the blanket wrapper deny did.
            if [ "$SCAN_DEPTH" -gt 0 ]; then
                echo "Inline shell payload runs a variable expansion (${cmd0}) that cannot be statically inspected; blocked (fail-closed)"
                return 1
            fi
            # Outside a payload, resolve a variable head (#971). A tracked value
            # holds no expansion, so another one can only come from a word of
            # the command itself, and this ends (`X=sudo; $X $SHELL -c ...`).
            case "$base" in
                *'$'*|*'}'*|*'`'*)
                    inspect_var_head "${tokens[@]}"
                    return $?
                    ;;
            esac
            ;;
    esac

    # Match on the basename so `/bin/rm` and `/usr/bin/git` are inspected too.
    case "$base" in
        eval) inspect_eval "${tokens[@]}" ;;
        bash|sh|zsh|dash|ksh|fish) inspect_inline_shell "${tokens[@]}" ;;
        rm)
            inspect_rm "${tokens[@]}" || return $?
            if [ "$EACH_INPUT" = 1 ]; then
                echo "rm through xargs, parallel or find -exec removes every input permanently. Confirm to proceed, or list the inputs first."
                return 2
            fi
            return 0
            ;;
        chmod) inspect_chmod "${tokens[@]}" ;;
        git) inspect_git "${tokens[@]}" ;;
        find) inspect_find "${tokens[@]}" ;;
        gh) inspect_gh "${tokens[@]}" ;;
        *) return 0 ;;
    esac
}

# Cross-subcommand pattern: detect "fetch | shell-interpreter" by looking at
# the sequence of sub-commands. The splitter places the curl/wget on one line
# and the receiving interpreter on the next; it also emits a substitution's
# inner command before its outer command, so `eval "$(curl ...)"` and
# `source <(curl ...)` reach this check as curl followed by eval/source.
# is_fetch <sub-command> <head>
is_fetch() {
    case "${2##*/}" in
        curl|wget) return 0 ;;
    esac
    case "$1" in
        curl*|*' curl '*|*' curl'|wget*|*' wget '*|*' wget') return 0 ;;
    esac
    return 1
}

# fetch_receiver <head>: the verdict on the command after a fetch, with the
# wrappers already gone from <head>.
fetch_receiver() {
    local refused="Remote script execution via pipe blocked for security"
    case "$1" in
        '$SHELL'|'${SHELL}'|'$BASH'|'${BASH}')
            echo "$refused"
            return 1
            ;;
    esac
    case "${1##*/}" in
        sh|bash|zsh|dash|ksh|python|python2|python3|perl|ruby|node|eval|source|.)
            echo "$refused"
            return 1
            ;;
    esac
    case "$1" in
        '$'*|'`'*)
            echo "A download reaches a command name that cannot be resolved (${1}); if it is a shell, this is remote execution. Confirm to proceed."
            return 2
            ;;
    esac
    return 0
}

# --- Text a shell reads as commands on standard input (#1029) ----------------
# `echo 'rm -rf /' | bash` and `bash <<< 'rm -rf /'` run the same command as
# `bash -c 'rm -rf /'`. The text an echo or printf writes, or a here-string
# word, is inspected as the payload of a shell that reads its commands from
# standard input. Any other producer (`cat x | bash`) is not.

# raw_expansion <word as written>: RAW_EXP is 0 when the word holds no
# expansion outside single quotes, 1 for a parameter expansion or a $'...' /
# $"..." string, 2 for a command or process substitution (the splitter leaves
# `$()` for one).
raw_expansion() {
    local s="$1" q="" ch next i len=${#1}
    RAW_EXP=0
    for ((i = 0; i < len; i++)); do
        ch="${s:$i:1}"
        if [ "$q" = "'" ]; then
            [ "$ch" != "'" ] || q=""
            continue
        fi
        next="${s:$((i + 1)):1}"
        case "$ch" in
            '\') i=$((i + 1)) ;;
            "'") [ "$q" = '"' ] || q="'" ;;
            '"') if [ "$q" = '"' ]; then q=""; else q='"'; fi ;;
            '`') RAW_EXP=2; return 0 ;;
            '<'|'>') [ "$q" = '"' ] || [ "$next" != '(' ] || { RAW_EXP=2; return 0; } ;;
            '$')
                case "$next" in
                    '(') RAW_EXP=2; return 0 ;;
                    [A-Za-z_0-9'{@*#?$!'-]) RAW_EXP=1 ;;
                    "'"|'"') [ "$q" = '"' ] || RAW_EXP=1 ;;
                esac
                ;;
        esac
    done
    return 0
}

# redir_word <word as written>: REDIR is empty when the word is no redirection,
# `here` for a here-string and `other` for any other redirection. REDIR_NEXT is
# 1 when the target is the next word. Where a redirection points does not
# matter to the standard input rule (#1033): with a pipe, zsh (MULTIOS, on by
# default) writes standard output to the pipe as well as to the file, so
# `echo x > f | bash` and `echo x >&2 | bash` still feed bash, and it reads
# the pipe before the file or the here-string of `bash < f` and
# `bash <<< y`. Claude Code runs a command in bash or zsh; the rule takes what
# either would run.
redir_word() {
    REDIR=""
    REDIR_NEXT=0
    case "${1#[0-9]}" in
        '<('*|'>('*) return 0 ;;
        '<<<') REDIR=here; REDIR_NEXT=1; return 0 ;;
        '<<<'*) REDIR=here; return 0 ;;
        '<'|'>'|'>>'|'<&'|'>&'|'>|'|'<>'|'<<'|'<<-') REDIR=other; REDIR_NEXT=1; return 0 ;;
        '<'*|'>'*) REDIR=other; return 0 ;;
    esac
    case "$1" in
        '&>'|'&>>') REDIR=other; REDIR_NEXT=1 ;;
        '&>'*) REDIR=other ;;
    esac
    return 0
}

# shell_escapes <echo|printf> <text>: the text with the backslash escapes of
# `echo -e` or of a printf format applied, in ESCAPED. `\"` and `\'` are
# escapes of printf only. Fails when an escape asks for a character that is not
# computed here (\0, \x, \u, \c, \e, \a, ...).
shell_escapes() {
    local mode="$1" s="$2" out="" ch i len=${#2}
    for ((i = 0; i < len; i++)); do
        ch="${s:$i:1}"
        if [ "$ch" != '\' ] || [ $((i + 1)) -ge "$len" ]; then
            out+="$ch"
            continue
        fi
        i=$((i + 1))
        ch="${s:$i:1}"
        case "$ch" in
            '\') out+='\' ;;
            n) out+=$'\n' ;;
            t) out+=$'\t' ;;
            '"'|"'") if [ "$mode" = printf ]; then out+="$ch"; else out+="\\$ch"; fi ;;
            [abcefrvEuUx0-7]) return 1 ;;
            *) out+="\\$ch" ;;
        esac
    done
    ESCAPED="$out"
}

# printf_text <format> <argument>...: what printf writes, in PRINTED. Only %s
# and %% are formatted, and the format is reused while arguments remain, as
# printf does. Fails on any other conversion or on an escape shell_escapes
# does not compute.
printf_text() {
    local fmt="$1" out="" ch i len=${#1} ai=0 used
    shift
    while :; do
        used=0
        for ((i = 0; i < len; i++)); do
            ch="${fmt:$i:1}"
            case "$ch" in
                '\')
                    shell_escapes printf "${fmt:$i:2}" || return 1
                    out+="$ESCAPED"
                    i=$((i + 1))
                    ;;
                '%')
                    i=$((i + 1))
                    case "${fmt:$i:1}" in
                        '%') out+='%' ;;
                        s)
                            used=1
                            ai=$((ai + 1))
                            if [ "$ai" -le $# ]; then out+="${!ai}"; fi
                            ;;
                        *) return 1 ;;
                    esac
                    ;;
                *) out+="$ch" ;;
            esac
        done
        [ "$used" = 1 ] && [ "$ai" -lt $# ] || break
    done
    PRINTED="$out"
}

# real_words <sub-command>: the words of a sub-command as written in RW_RAW and
# after quote removal in RW_VAL, and in RW_HEAD the index of its real command,
# the grammar and the wrappers in front of it gone (RW_VAL holds that command
# name without them). RW_HEAD is -1 when there is none, or when a wrapper
# turned the words into a payload (`env -S`, watch). Changes the globals of
# strip_compound_syntax and strip_wrappers, so run it in a subshell.
real_words() {
    local w n end="$RW_END"
    local -a tokens=()
    RW_RAW=()
    RW_VAL=()
    RW_HEAD=-1
    while IFS= read -r w; do
        RW_RAW+=("$w")
    done < <(TOKENIZE_RAW=1 tokenize_argv "$1")
    for w in ${RW_RAW[@]+"${RW_RAW[@]}"}; do
        case "$w" in
            *"'"*|*'"'*|*'\'*) unquote_word "$w"; RW_VAL+=("$UNQUOTED") ;;
            *) RW_VAL+=("$w") ;;
        esac
    done
    n=${#RW_VAL[@]}
    tokens=(${RW_VAL[@]+"${RW_VAL[@]}"} "$end")
    strip_compound_syntax
    strip_wrappers
    [ ${#tokens[@]} -gt 1 ] && [ "${tokens[${#tokens[@]}-1]}" = "$end" ] || return 0
    RW_HEAD=$((n + 1 - ${#tokens[@]}))
    RW_VAL[$RW_HEAD]="${tokens[0]}"
}

# producer_text <sub-command>: what an echo or printf sub-command writes to the
# pipe. STDIN_KIND is `none` when it is neither or writes nothing, `text`
# when STDIN_TEXTS holds the text (two readings for an echo with a backslash:
# bash's echo leaves escapes alone, zsh's and dash's apply them), `unknown`
# when it holds an expansion or an escape or format not computed here, and
# `subst` when that expansion is a command substitution.
producer_text() {
    local i n w v exp=0 rest text name
    local -a words=()
    STDIN_KIND=none
    STDIN_TEXTS=()
    real_words "$1"
    [ "$RW_HEAD" -ge 0 ] || return 0
    name="${RW_VAL[$RW_HEAD]##*/}"
    case "$name" in
        echo|printf) ;;
        *) return 0 ;;
    esac
    # A redirection, also one in front of the command (`>f echo x`), is no
    # text, and it does not keep the text from the pipe (redir_word).
    n=${#RW_RAW[@]}
    for ((i = 0; i < n; i++)); do
        [ "$i" -ne "$RW_HEAD" ] || continue
        w="${RW_RAW[$i]}"
        redir_word "$w"
        case "$REDIR" in
            '') [ "$i" -gt "$RW_HEAD" ] || continue ;;
            *) i=$((i + REDIR_NEXT)); continue ;;
        esac
        raw_expansion "$w"
        [ "$RAW_EXP" -le "$exp" ] || exp="$RAW_EXP"
        words+=("${RW_VAL[$i]}")
    done
    if [ "$name" = printf ]; then
        case "${words[0]:-}" in
            -v*) return 0 ;;
            --) words=("${words[@]:1}") ;;
        esac
        # printf with no format writes nothing.
        [ ${#words[@]} -gt 0 ] || return 0
    else
        while [ ${#words[@]} -gt 0 ]; do
            v="${words[0]}"
            rest="${v#-}"
            case "$v" in
                -?*) [ -z "${rest//[neE]/}" ] || break ;;
                *) break ;;
            esac
            words=("${words[@]:1}")
        done
    fi
    case "$exp" in
        1) STDIN_KIND=unknown; return 0 ;;
        2) STDIN_KIND=subst; return 0 ;;
    esac
    if [ "$name" = printf ]; then
        if printf_text ${words[@]+"${words[@]}"}; then
            STDIN_KIND=text
            STDIN_TEXTS=("$PRINTED")
        else
            STDIN_KIND=unknown
        fi
        return 0
    fi
    text=""
    for v in ${words[@]+"${words[@]}"}; do
        text="${text:+$text }$v"
    done
    STDIN_KIND=text
    STDIN_TEXTS=("$text")
    case "$text" in
        *'\'*)
            if shell_escapes echo "$text"; then
                STDIN_TEXTS+=("$ESCAPED")
            else
                STDIN_KIND=unknown
            fi
            ;;
    esac
    return 0
}

# inspect_stdin_shell <sub-command> <producer sub-command> <fetch before it>:
# the verdict on a shell that reads its commands from standard input, when
# that input is a here-string or what an echo or printf writes. Every
# here-string and the pipe are read, as zsh reads them one after the other
# (redir_word). A receiver that cannot be resolved asks when the text would be
# refused or asks.
inspect_stdin_shell() {
    local sub="$1" psub="$2" fetched="$3"
    local head kind w v i n has_s=0 opts=1 unknown=0
    local -a texts=()
    real_words "$sub"
    [ "$RW_HEAD" -ge 0 ] || return 0
    head="${RW_VAL[$RW_HEAD]}"
    case "$head" in
        '$SHELL'|'${SHELL}'|'$BASH'|'${BASH}') kind=shell ;;
        '$'*|'`'*) kind=unresolved ;;
        *)
            case "${head##*/}" in
                bash|sh|zsh|dash|ksh|fish) kind=shell ;;
                *) return 0 ;;
            esac
            ;;
    esac
    # A redirection may also stand in front of the command (`<<< x bash`).
    n=${#RW_RAW[@]}
    for ((i = 0; i < n; i++)); do
        [ "$i" -ne "$RW_HEAD" ] || continue
        w="${RW_RAW[$i]}"
        redir_word "$w"
        case "$REDIR" in
            here)
                if [ "$REDIR_NEXT" = 1 ]; then
                    w="${RW_RAW[$((i + 1))]:-}"
                    v="${RW_VAL[$((i + 1))]:-}"
                else
                    w="${w#*<<<}"
                    unquote_word "$w"
                    v="$UNQUOTED"
                fi
                raw_expansion "$w"
                if [ "$RAW_EXP" = 0 ]; then
                    texts+=("$v")
                else
                    unknown=1
                fi
                i=$((i + REDIR_NEXT))
                continue
                ;;
            '') [ "$i" -gt "$RW_HEAD" ] || continue ;;
            *) i=$((i + REDIR_NEXT)); continue ;;
        esac
        if [ "$opts" = 1 ]; then
            case "${RW_VAL[$i]}" in
                -o|+o|-O|+O|--rcfile|--init-file) i=$((i + 1)); continue ;;
                --) opts=0; continue ;;
                --*|+*) continue ;;
                -*)
                    # A -c payload is inspected as an inline shell.
                    case "${RW_VAL[$i]}" in
                        *c*) return 0 ;;
                        *s*) has_s=1 ;;
                    esac
                    continue
                    ;;
            esac
        fi
        # An operand is a script file, unless -s makes it an argument.
        [ "$has_s" = 1 ] || return 0
        opts=0
    done

    local label="${head##*/} stdin"
    STDIN_KIND=none
    STDIN_TEXTS=()
    [ -z "$psub" ] || producer_text "$psub"
    # An echo whose escapes are not computed still has its literal reading.
    texts+=(${STDIN_TEXTS[@]+"${STDIN_TEXTS[@]}"})
    case "$STDIN_KIND" in
        unknown) unknown=1 ;;
        subst)
            # `echo "$(curl ...)" | bash` is `curl ... | bash`.
            if [ "$fetched" = 1 ]; then
                fetch_receiver "$head"
                return $?
            fi
            unknown=1
            ;;
    esac
    [ ${#texts[@]} -gt 0 ] || [ "$unknown" = 1 ] || return 0

    local t out rc reason=""
    if [ "$unknown" = 1 ]; then
        reason="The text that ${head} reads as commands on standard input holds an expansion, an escape or a printf format that cannot be inspected statically. Confirm to proceed."
    fi
    for t in ${texts[@]+"${texts[@]}"}; do
        rc=0
        out=$(inspect_payload "$label" "$t") || rc=$?
        case "$rc" in
            0) ;;
            2) [ -n "$reason" ] || reason="$out" ;;
            *)
                if [ "$kind" = shell ]; then
                    echo "$out"
                    return 1
                fi
                reason="$out"
                break
                ;;
        esac
    done
    [ -n "$reason" ] || return 0
    if [ "$kind" = unresolved ]; then
        reason="${reason%"$DCG_RS"*}"
        echo "The command name comes from ${head}, which cannot be resolved statically; if it is a shell, the text on its standard input would be refused (${reason}). Confirm to proceed."
    else
        echo "$reason"
    fi
    return 2
}

# Recursively flatten sub-commands: a single splitter pass leaves the
# *inner* contents of `$(...)`, `<(...)`, and backticks intact (e.g. the
# splitter emits `curl X | bash` as one line when it appears inside a
# subshell). Walk the output and re-split until idempotent so chained
# fetch-pipe-shell payloads inside substitutions are detected.
flatten_subcommands() {
    local cmd="$1"
    local current_lines next_lines
    current_lines=$(split_subcommands "$cmd")
    while :; do
        next_lines=""
        local changed=0
        local line
        while IFS= read -r line; do
            [ -z "$line" ] && continue
            local sub
            sub=$(split_subcommands "$line")
            # If a sub-line splits into multiple lines, mark changed.
            if [ "$(printf '%s\n' "$sub" | wc -l)" -gt 1 ]; then
                changed=1
            fi
            next_lines+="${sub}"$'\n'
        done <<<"$current_lines"
        current_lines="$next_lines"
        [ "$changed" -eq 0 ] && break
    done
    printf '%s' "$current_lines"
}

# track_cd <argv...>: move EFF_CWD for a `cd`/`pushd` sub-command so that the
# work tree checks of later sub-commands look at the right directory.
track_cd() {
    shift
    local t target=""
    for t in "$@"; do
        case "$t" in
            -P|-L|-e|-@|--) continue ;;
            *) target="$t"; break ;;
        esac
    done
    if [ -z "$target" ]; then
        EFF_CWD="$HOME"
    else
        EFF_CWD=$(resolve_dir "$EFF_CWD" "$target")
    fi
}

# var_lookup <name>: print the tracked value of <name>; fails when untracked.
var_lookup() {
    local i
    for ((i = 0; i < ${#VAR_NAMES[@]}; i++)); do
        if [ "${VAR_NAMES[$i]}" = "$1" ]; then
            printf '%s\n' "${VAR_VALUES[$i]}"
            return 0
        fi
    done
    return 1
}

# var_forget <name>: stop tracking <name>.
var_forget() {
    local i
    for ((i = 0; i < ${#VAR_NAMES[@]}; i++)); do
        [ "${VAR_NAMES[$i]}" != "$1" ] || VAR_NAMES[i]=""
    done
    return 0
}

# track_assign <NAME=value>: record the value, or forget NAME when the value
# still holds an expansion (`$`, `$(`, a backtick), is an array (a value that
# starts with an opening parenthesis) or is an append (+=).
track_assign() {
    local name="${1%%=*}" value="${1#*=}" known=1 i
    case "$name" in *+) name="${name%+}"; known=0 ;; esac
    case "$name" in ''|[0-9]*|*[!A-Za-z0-9_]*) return 0 ;; esac
    case "$value" in *'$'*|*'`'*|'('*) known=0 ;; esac
    for ((i = 0; i < ${#VAR_NAMES[@]}; i++)); do
        if [ "${VAR_NAMES[$i]}" = "$name" ]; then
            [ "$known" = 1 ] || VAR_NAMES[i]=""
            VAR_VALUES[i]="$value"
            return 0
        fi
    done
    if [ "$known" = 1 ]; then
        VAR_NAMES+=("$name")
        VAR_VALUES+=("$value")
    fi
    return 0
}

# track_vars <argv...>: record the assignments of an assignment-only
# sub-command or of `export|declare|local|readonly|typeset NAME=value ...`,
# and forget what `unset NAME` removes (`unset -f NAME` removes a function).
track_vars() {
    local t forget=0
    case "$1" in
        unset)
            shift
            for t in "$@"; do
                case "$t" in -*f*) return 0 ;; esac
            done
            for t in "$@"; do
                case "$t" in -*) ;; *) var_forget "$t" ;; esac
            done
            return 0
            ;;
        export)
            shift
            ;;
        declare|local|readonly|typeset)
            shift
            # An array, a nameref or a case-converting variable does not hold
            # its literal value.
            for t in "$@"; do
                case "$t" in -*[aAnlu]*) forget=1 ;; esac
            done
            ;;
        *)
            # An array value may be split over words (`X=(rm -rf)`), so forget
            # it even though the other words are no assignments.
            local only=1
            for t in "$@"; do
                case "$t" in
                    *=*) case "${t#*=}" in '('*) track_assign "$t" ;; esac ;;
                    *) only=0 ;;
                esac
            done
            [ "$only" = 1 ] || return 0
            ;;
    esac
    for t in "$@"; do
        case "$t" in
            -*|+*) ;;
            *=*)
                if [ "$forget" = 1 ]; then var_forget "${t%%=*}"; else track_assign "$t"; fi
                ;;
            *) [ "$forget" = 0 ] || var_forget "$t" ;;
        esac
    done
    return 0
}

# inspect_unresolved_head <head> <args...>: nothing says what <head> runs, but
# it may be rm or a shell. Ask when the arguments would make rm refuse, or when
# the operand of a flag ending in c would make a shell refuse. The c must come
# last: `$TAR -cf "$archive" dir` has no payload. Everything else stays allowed
# (`$EDITOR file`, `"$PYTHON" x.py`, `$(date)`).
inspect_unresolved_head() {
    local head="$1" reason rc=0
    shift
    reason=$(inspect_rm rm "$@") || rc=$?
    if [ "$rc" != 0 ]; then
        echo "The command name comes from ${head}, which cannot be resolved statically; as rm this command would be refused (${reason}). Confirm to proceed."
        return 2
    fi
    while [ $# -gt 0 ]; do
        if [[ "$1" =~ ^-[A-Za-z]*c$ ]]; then
            shift
            reason=$(inspect_inline_shell "$head" -c "$@") || rc=$?
            [ "$rc" != 0 ] || return 0
            reason="${reason%"$DCG_RS"*}"
            echo "The command name comes from ${head}, which cannot be resolved statically; if it is a shell, this payload would be refused (${reason}). Confirm to proceed."
            return 2
        fi
        shift
    done
    return 0
}

# inspect_var_head <argv...>: argv[0] is an expansion outside a payload. A
# tracked `$NAME` / `${NAME}`, or the literal default of `${NAME:-word}`, is
# replaced by its words and inspected. Otherwise `$SHELL` and `$BASH` name
# a shell by definition and get its decision, and any other head is unresolved.
inspect_var_head() {
    local head="$1" name="" op="" word="" value="" known=0 w
    shift
    local re='^\$\{([A-Za-z_][A-Za-z0-9_]*)(:?[-=])(.*)\}$'
    if [[ "$head" =~ $re ]]; then
        name="${BASH_REMATCH[1]}"
        op="${BASH_REMATCH[2]}"
        word="${BASH_REMATCH[3]}"
    else
        case "$head" in
            '${'*'}') name="${head:2:${#head}-3}" ;;
            '$'*) name="${head:1}" ;;
        esac
        case "$name" in ''|[0-9]*|*[!A-Za-z0-9_]*) name="" ;; esac
    fi
    if [ -n "$name" ] && value=$(var_lookup "$name"); then
        known=1
    fi
    # `:-` and `:=` also take the word when the variable is empty. An empty
    # word says nothing about what runs when the variable is set.
    case "$op" in :*) [ -n "$value" ] || known=0 ;; esac
    if [ -n "$op" ] && [ "$known" = 0 ]; then
        case "$word" in
            ''|*'$'*|*'`'*) ;;
            *)
                value="$word"
                known=1
                ;;
        esac
    fi
    if [ "$known" = 1 ]; then
        local -a words=()
        set -f
        for w in $value; do words+=("$w"); done
        set +f
        inspect_argv ${words[@]+"${words[@]}"} "$@"
        return $?
    fi
    case "$head" in
        '$SHELL'|'${SHELL}'|'$BASH'|'${BASH}')
            inspect_inline_shell "$head" "$@"
            return $?
            ;;
    esac
    inspect_unresolved_head "$head" "$@"
}

# add_ask <reason>: collect an ask in the caller's `asks`, once, and its remedy
# in the caller's `remedies`; `unremedied` becomes 1 when an ask has none
# (#1094). A reason that inspect_command printed for a payload ends in DCG_RS
# and the remedy of all its asks, empty when one of them has none; any other
# reason is one ask, looked up in dcg_remedy.
add_ask() {
    local reason="$1" remedy
    case "$reason" in
        *"$DCG_RS"*)
            remedy="${reason##*"$DCG_RS"}"
            reason="${reason%"$DCG_RS"*}"
            ;;
        *)
            dcg_remedy "$reason"
            remedy="$DCG_REMEDY"
            ;;
    esac
    case "; $asks; " in
        *"; $reason; "*) return 0 ;;
    esac
    asks="${asks:+$asks; }$reason"
    if [ -z "$remedy" ]; then
        unremedied=1
    else
        case " $remedies " in
            *" $remedy "*) ;;
            *) remedies="${remedies:+$remedies }$remedy" ;;
        esac
    fi
}

# Run inspection across every sub-command. A deny short-circuits; asks are
# collected and reported only when nothing denies.
inspect_command() {
    # A backslash-newline is no separator: `rm \<newline>-rf ~` is one command.
    local continuation=$'\\\n'
    local cmd="${1//"$continuation"/}"
    local asks="" remedies="" unremedied=0 sub rc reason head t k
    local prev_fetch=0 prev2_fetch=0 this_fetch
    local prev_sub="" prev_head="" prev2_sub="" prev2_head="" psub fetched stdin_check
    # A payload of `xargs sh -c '...'` runs once per input as well.
    local each_input="$EACH_INPUT"
    local -a cwd_stack=()
    while IFS= read -r sub; do
        [ -z "$sub" ] && continue

        # Structural: any token that originally embedded ${IFS}/$IFS is
        # almost certainly an obfuscation. Flag at sub-command level.
        case "$sub" in
            *'${IFS}'*|*'$IFS'*)
                echo "Suspicious IFS-based whitespace obfuscation in command"
                return 1
                ;;
        esac

        # Tokenize this sub-command into argv, without the shell grammar.
        local -a tokens=()
        while IFS= read -r t; do
            tokens+=("$t")
        done < <(tokenize_argv "$sub")
        strip_compound_syntax
        local -a argv=(${tokens[@]+"${tokens[@]}"})

        # The command behind any wrappers receives a fetch.
        EACH_INPUT="$each_input"
        strip_wrappers
        head="${tokens[0]:-}"

        # Cross-subcommand: fetch piped to interpreter. The inner command of a
        # substitution stands between a fetch and a `$(...)` receiver.
        rc=0
        reason=""
        if [ "$prev_fetch" = 1 ]; then
            reason=$(fetch_receiver "$head") || rc=$?
        elif [ "$prev2_fetch" = 1 ]; then
            case "$head" in
                '$('*|'`'*) reason=$(fetch_receiver "$head") || rc=$? ;;
            esac
        fi
        case "$rc" in
            0) ;;
            2) add_ask "$reason" ;;
            *)
                echo "$reason"
                return 1
                ;;
        esac

        # A shell that reads its commands from standard input: a here-string,
        # or what the echo or printf before it writes (#1029). The cheap tests
        # come first, so that other commands pay nothing for this.
        # The inner command of a substitution stands between the producer and
        # a `$(...)` receiver, as between a fetch and one.
        psub=""
        fetched="$prev2_fetch"
        case "$head" in
            '$('*|'`'*)
                case "${prev2_head##*/}" in
                    echo|printf) psub="$prev2_sub"; fetched=0 ;;
                esac
                ;;
            *)
                case "${prev_head##*/}" in
                    echo|printf) psub="$prev_sub" ;;
                esac
                ;;
        esac
        stdin_check=0
        if [ -n "$psub" ]; then
            stdin_check=1
        else
            case "$sub" in
                *'<<<'*) stdin_check=1 ;;
            esac
        fi
        if [ "$stdin_check" = 1 ]; then
            case "$head" in
                '$'*|'`'*) ;;
                *)
                    case "${head##*/}" in
                        bash|sh|zsh|dash|ksh|fish) ;;
                        *) stdin_check=0 ;;
                    esac
                    ;;
            esac
        fi
        if [ "$stdin_check" = 1 ]; then
            rc=0
            reason=$(inspect_stdin_shell "$sub" "$psub" "$fetched") || rc=$?
            case "$rc" in
                0) ;;
                2) add_ask "$reason" ;;
                *)
                    echo "$reason"
                    return 1
                    ;;
            esac
        fi

        prev2_fetch="$prev_fetch"
        this_fetch=0
        if is_fetch "$sub" "$head"; then this_fetch=1; fi
        prev_fetch="$this_fetch"
        prev2_sub="$prev_sub"
        prev2_head="$prev_head"
        prev_sub="$sub"
        prev_head="$head"

        for ((k = 0; k < SUBSHELL_OPENS; k++)); do
            cwd_stack+=("$EFF_CWD")
        done

        case "${argv[0]:-}" in
            cd|pushd) track_cd "${argv[@]}" ;;
            export|declare|local|readonly|typeset|unset|*=*) track_vars "${argv[@]}" ;;
        esac

        rc=0
        reason=$(inspect_argv ${argv[@]+"${argv[@]}"}) || rc=$?
        case "$rc" in
            0) ;;
            2) add_ask "$reason" ;;
            *)
                echo "${reason:-dangerous-command-guard: inspection failed (fail-closed)}"
                return 1
                ;;
        esac

        # A subshell's `cd` ends with it.
        for ((k = 0; k < SUBSHELL_CLOSES; k++)); do
            [ ${#cwd_stack[@]} -gt 0 ] || break
            EFF_CWD="${cwd_stack[${#cwd_stack[@]}-1]}"
            cwd_stack=("${cwd_stack[@]:0:${#cwd_stack[@]}-1}")
        done
    done < <(flatten_subcommands "$cmd")
    if [ -n "$asks" ]; then
        # The remedy follows DCG_RS; add_ask and dcg_check take it off again.
        [ "$unremedied" = 0 ] || remedies=""
        printf '%s%s%s\n' "$asks" "$DCG_RS" "$remedies"
        return 2
    fi
    return 0
}

# dcg_check <command> <cwd>
#   The verdict on <command> run in <cwd>. Ends in one of the four verdict
#   functions; does not return. Sets the globals CMD and HOOK_CWD, which the
#   inspectors and the verdict functions read.
dcg_check() {
    CMD="$1"
    HOOK_CWD="$2"
    EFF_CWD="$HOOK_CWD"

    # Performance guard: the pure-bash tokenizer walks the input character by
    # character and bash substring operations are O(n), making the splitter
    # effectively O(n^2). For very large inputs (e.g. a 1 MB pasted blob) the
    # parser would exceed the 2-second budget, so fall back to a coarse regex
    # scan. This trades fine-grained sub-command analysis for a hard latency
    # bound: coarse_scan denies the deny-tier shapes and asks on any keyword of
    # an ask arm, so a long command cannot hide one of them at its end (#971).
    DCG_TOKENIZER_MAX_BYTES="${DCG_TOKENIZER_MAX_BYTES:-16384}"
    if [ "${#CMD}" -gt "$DCG_TOKENIZER_MAX_BYTES" ]; then
        COARSE_TEXT=$(coarse_prepare "$CMD") || COARSE_TEXT="$CMD"
        [ -n "$COARSE_TEXT" ] || COARSE_TEXT="$CMD"
        # A recursive rm is left to coarse_scan, which knows the deny tier (#1027).
        if coarse_has "$COARSE_TEXT" 'chmod\s+(0?777|a\+rwx|[246][0-9][0-9][0-9])'; then
            deny_response "Dangerous permission change (777/a+rwx) blocked for security"
        fi
        # A wrapper may stand in front of the receiver (#991), and a subshell or a
        # group around it (#1034).
        if coarse_has "$COARSE_TEXT" '(curl|wget)\s.*\|\s*([({]\s*)*((sudo|doas|env|exec|nohup|command|time)\s+(-\S+\s+|[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*)?("?\$\{?(SHELL|BASH)\}?"?|(\S*/)?(sh|bash|zsh|dash|python[23]?|perl|ruby|node))([[:space:];&|)]|$)'; then
            deny_response "Remote script execution via pipe blocked for security"
        fi
        coarse_scan
        allow_with_context "Coarse-scan allow (input exceeds tokenizer budget of ${DCG_TOKENIZER_MAX_BYTES} bytes)"
    fi

    RC=0
    REASON=$(inspect_command "$CMD") || RC=$?
    case "$RC" in
        0) allow_response ;;
        2)
            case "$REASON" in
                *"$DCG_RS"*) ask_response "${REASON%"$DCG_RS"*}" "${REASON##*"$DCG_RS"}" ;;
                *) ask_response "$REASON" "" ;;
            esac
            ;;
        *) deny_response "${REASON:-dangerous-command-guard: inspection failed (fail-closed)}" ;;
    esac
}

# CLI: run directly, not sourced. A block or an ask always carries a reason on
# stderr: on Codex an exit code 2 with empty stderr does not block
# (docs/design/tool-neutral-layout.md, Run Results). An end without a verdict
# (a missing argument, an error under set -e) becomes a block with a reason.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -euo pipefail
    GUARD_VERDICT_GIVEN=0
    dcg_cli_verdict() {
        GUARD_VERDICT_GIVEN=1
        case "$1" in
            0) [ -z "${2:-}" ] || printf '%s\n' "$2" ;;
            3)
                printf '%s\n' "${2:-dangerous-command-guard: asks without a reason}" >&2
                # The remedy of an ask, if it has one (#1094).
                [ -z "${3:-}" ] || printf '%s\n' "$3"
                ;;
            *) printf '%s\n' "${2:-dangerous-command-guard: blocked without a reason (fail-closed)}" >&2 ;;
        esac
        exit "$1"
    }
    deny_response() { dcg_cli_verdict 2 "${1:-}"; }
    ask_response() { dcg_cli_verdict 3 "${1:-}" "${2:-}"; }
    allow_response() { dcg_cli_verdict 0 ""; }
    allow_with_context() { dcg_cli_verdict 0 "${1:-}"; }
    dcg_cli_exit() {
        local rc=$?
        [ "$GUARD_VERDICT_GIVEN" = 1 ] && exit "$rc"
        printf '%s\n' "dangerous-command-guard: the guard ended without a verdict (exit $rc), blocking (fail-closed)" >&2
        exit 2
    }
    trap dcg_cli_exit EXIT
    if [ "$#" -lt 1 ]; then
        deny_response "usage: dangerous-command-guard.sh <command> [<cwd>]; no command given, blocking (fail-closed)"
    fi
    # Without the tokenizer the rules cannot split the command; the source
    # above failed without stopping (set -e comes after it), so stop here.
    if ! command -v tokenize_argv > /dev/null 2>&1; then
        deny_response "dangerous-command-guard: lib/tokenize-shell.sh not found beside the guard or in ../lib, blocking (fail-closed)"
    fi
    dcg_check "$1" "${2:-$PWD}"
fi
