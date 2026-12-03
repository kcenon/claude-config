#Requires -Version 7.0

# dangerous-command-guard.ps1 (core guard)
# Denies irreversible shell operations and asks before destructive local ones.
# Input: a shell command string and the directory it runs in; no hook payload.
# Verdict: allow, block (deny) or ask, with a reason (#1077).
#
# Two ways to use this file:
#   Library: define the four verdict functions, dot-source this file, then
#     call Invoke-DangerousCommandGuard -CMD <command> -hookCwd <cwd>. It ends
#     in exactly one call of
#       Respond-Deny <reason>              block
#       Respond-Ask <reason> [<remedy>]    ask
#       Respond-Allow                      allow
#       Respond-AllowWithContext <note>    allow, with a note for the model
#     and none of them may return. The Claude Code entry
#     adapters/claude/hooks/dangerous-command-guard.ps1 defines them to answer
#     in Claude Code's JSON and to write the decision log.
#   CLI: pwsh -NoProfile -File dangerous-command-guard.ps1 <command> [<cwd>]
#     exit 0 allow (a note, if any, on stdout), exit 2 block, exit 3 ask. The
#     reason of a block or an ask is on stderr and never empty. An ask with a
#     remedy has the remedy on stdout. Any other end, a missing argument among
#     them, becomes exit 2 with a reason. <cwd> defaults to the current
#     directory. The CLI writes no decision log.
#
# Remedy (#1094): an ask whose concern the caller can remove by itself carries
# a second text, the steps that remove it (Get-DcgRemedy, the same table as
# dcg_remedy in the bash twin, which explains the rule).
#
# PowerShell twin of dangerous-command-guard.sh; the decision tiers, payload
# scanning and logging rules are documented there and mirrored here:
#   deny  - recursive rm of a root (/, C:\, \\server\share), a top-level
#           directory, a home directory, ~ or $HOME, by its spelling or by the
#           path it resolves to (#1027); fetch piped to an interpreter; chmod
#           777 / setuid; IFS obfuscation; a direct push to main/master/develop;
#           gh repo delete; gh api DELETE repos/<o>/<r>.
#   ask   - git reset --hard, git checkout -- <path> / . / -f, git switch -f /
#           --force / --discard-changes, git restore without --staged (dirty
#           work tree only); git clean -f; git stash drop|clear; git push
#           --force / -f / +<ref>; git push --delete / -d / <remote> :<ref>;
#           recursive rm of ., .., *, .*, .git, a path outside the repository
#           or any other absolute path; find -delete / -exec rm; gh <group>
#           delete|delete-asset; every other gh api DELETE.
#   allow - everything else, including a recursive rm below a session temp
#           root (/tmp/claude-<uid>, the temp path, the macOS per-user temp
#           directory) whose resolved path stays below it too.
# `bash|sh|... -c` and `eval` payloads are inspected recursively (depth 3);
# an uninspectable payload is denied. So is the text a shell reads as commands
# on standard input: a here-string, or what an echo or printf before it writes
# (#1029); text that cannot be known statically asks. Outside a payload, a
# `$X` / `${X}` / `${X:-word}` command head is resolved from an earlier
# assignment (`X=value`, or through export, declare, local, readonly or
# typeset; unset forgets it), else from its default word. `$SHELL` and `$BASH`
# are inspected as a shell. Any other unresolved head, and a `$(...)` or
# backtick head at any depth, asks when its arguments would make rm deny or
# ask, or when the operand of a flag ending in c would make a shell deny or
# ask. The real command of a sub-command
# is found first (#991): shell grammar goes, then leading assignments and
# redirections, then known wrappers with their own flags. rm through xargs,
# parallel or find -exec always asks. A fetch piped to a shell through a wrapper
# or `$SHELL` denies; to any other unresolved head it asks. Input over the
# tokenizer budget gets a regex scan of the text with continuations joined and
# quoted prose blanked: deny-tier shapes deny; ask-arm keywords, a git push with
# no refspec and an unresolved command name with a recursive flag ask.

$script:MaxPayloadDepth = 3
# $true while inspecting a command that runs once per input (xargs, find -exec).
$script:EachInput = $false

# --- Sub-command tokenization (PowerShell parity port of Issue #476) -------
# Mirrors lib/tokenize-shell.sh. The PowerShell port walks the
# command character-by-character, splits on shell separators while respecting
# quote contexts, and inspects argv[0] of every sub-command rather than
# regex-matching the raw string.
#
# The scan loops are labelled: inside a PowerShell `switch`, a bare
# `continue` only leaves the switch, so the loop's `$i++` ran as well and the
# character after an escape, `$(` or `&&` was skipped (`\rm` read as `r`).
# ----------------------------------------------------------------------------

# Line-based match with a time budget. $script:CoarseOptions drops backtracking
# where the runtime can (.NET 7+); on an older one, which #Requires still admits,
# the budget keeps a crafted input from stalling the hook. Either way the caller
# asks when the budget runs out.
function Test-CoarseMatch {
    param([string]$Text, [string]$Pattern)
    return [regex]::IsMatch($Text, $Pattern, $script:CoarseOptions, $script:CoarseBudget)
}

function Respond-CoarseAsk {
    param([string]$What, [int]$Budget)
    $reason = "Input of $($CMD.Length) bytes exceeds the tokenizer budget ($Budget bytes) and contains $What, so it was not inspected in full. Confirm to proceed."
    Respond-Ask $reason (Get-DcgRemedy $reason)
}

# The text the coarse regexes read (#981); see coarse_prepare in the bash twin.
# This is a per-line loop because NonBacktracking rejects lookaround.
function Get-CoarseText {
    param([string]$Text)
    $keep = '\\.|''[^''\s]*''|"([^"\\\s]|\\.)*"'
    $blank = '''[^'']*\s[^'']*''|"([^"\\]|\\.)*\s([^"\\]|\\.)*"'
    $spansRx = [regex]::new('\\.|''[^'']*''|"([^"\\]|\\.)*"', $script:CoarseOptions, $script:CoarseBudget)
    # A pipe into a shell (also behind a wrapper, as $SHELL, or in a subshell or
    # a group, #1034) and a shell word right before a here-string keep their
    # spans too (#1029).
    $shells = '(bash|sh|zsh|dash|ksh|fish)'
    $piped = '\|\s*([({]\s*)*((sudo|doas|env|exec|nohup|command|time)\s+(-\S+\s+|[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*)?("?\$\{?(SHELL|BASH)\}?"?|(\S*/)?' + $shells + ')(\s|[;&|)]|$)'
    $runRx = [regex]::new('\$\(|`|(^|[^\w.-])(bash|sh|zsh|dash|ksh|fish|eval)\s|\s-[A-Za-z]*c\s+["'']|' + $piped + '|(^|[^\w.-])' + $shells + '<<<', $script:CoarseOptions, $script:CoarseBudget)
    $blankRx = [regex]::new("($keep)|$blank", $script:CoarseOptions, $script:CoarseBudget)
    $quotes = [char[]]@('"', "'")
    $lines = $Text.Replace("`r`n", "`n").Replace("\`n", ' ').Split("`n")
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line.IndexOfAny($quotes) -lt 0) { continue }
        if ($spansRx.Replace($line, '').IndexOfAny($quotes) -ge 0) { break }
        if (-not $runRx.IsMatch($line)) { $lines[$i] = $blankRx.Replace($line, '$1') }
    }
    return ($lines -join "`n")
}

# The deny and ask tiers for input over the tokenizer budget (#971); see
# coarse_scan in the bash twin. Any keyword of an ask arm asks, because the
# arm's own conditions were not evaluated.
function Invoke-CoarseScan {
    param([string]$Text, [int]$Budget)
    $opts = $script:CoarseOptions; $limit = $script:CoarseBudget
    # A command word start, one sub-command's text, a space, a quote, and the
    # end of a word.
    $W = '(^|[^\w.-])'; $G = '[^;&|\r\n]*'; $S = '[ \t]'; $Q = '["'']'
    $E = '([ \t"'';&|)]|$)'
    $git = "${W}git${S}(${G}${S})?"
    $rec = '(-[A-Za-z]*[rR][A-Za-z]*|--recursive)'
    $rm = "${W}rm${S}(${G}${S})?"
    $rmr = "${rm}${rec}"
    $hm = '(~|\$HOME|\$\{HOME\})'
    # The absolute paths of the deny tier (#1027): a root, a top-level
    # directory, /private/<dir>, and a home directory, also on a drive or a
    # share. A deeper path asks through the rm -r arm below; the coarse scan
    # resolves no path.
    $seg = '[^/\\\s"'';&|)]+'
    $sep = '[\\/]'
    $denied = "(${hm}/*|/+((private|Users|home)/+${seg}/*|${seg}/*)?|[A-Za-z]:${sep}+(([Uu][Ss][Ee][Rr][Ss]${sep}+)?${seg}${sep}*)?|\\\\${seg}(\\${seg}(\\${seg})?)?\\*)${Q}?"
    # `git`, its global options as in Inspect-Git, and `push`: only those or an
    # expansion may come between them, so `git stash push` is not a push.
    $pushed = "${W}git(${S}+((-C|-c|--git-dir|--work-tree|--namespace|--super-prefix)${S}+\S+|-\S*|${Q}?\`$\S*))*${S}+push"

    # A command name that cannot be resolved may be rm, as on the tokenized path
    # (#991). It holds no command word, and it must not pre-empt a deny below.
    $unresolved = Test-CoarseMatch $Text "(^|[;&|(])${S}*${Q}?\`$\S*${S}+(${G}${S})?${rec}${E}"
    $unresolvedWhat = 'a command name that cannot be resolved, with a recursive flag'

    # Cheap prefilter: none of the command words, nothing else to scan.
    if (-not (Test-CoarseMatch $Text '(rm|git|gh|find)')) {
        if ($unresolved) { Respond-CoarseAsk $unresolvedWhat $Budget }
        return
    }

    # A recursive flag and a denied target, in either order.
    if ((Test-CoarseMatch $Text "${rmr}${S}(${G}${S})?${Q}?${denied}${E}") -or
        (Test-CoarseMatch $Text "${rm}${Q}?${denied}${S}(${G}${S})?${rec}${E}")) {
        Respond-Deny 'Dangerous recursive delete of the root, a top-level directory or a home directory blocked for safety'
    }

    # One git push per line, cut at a redirection or a comment, without the
    # dry runs: those update nothing (push-target-guard, #782). Whole-text
    # replaces, so a line full of pushes costs no per-match loop. Count runs
    # the search, so that a timeout surfaces here and reaches the caller.
    $found = [regex]::Matches($Text, "${pushed}(${S}${G}|[)""']|" + '$)', $opts, $limit)
    $push = if ($found.Count -gt 0) { $found.Value -join "`n" } else { '' }
    $push = [regex]::Replace($push, "${S}+([0-9]*[<>]|#).*", '', $opts, $limit)
    $push = [regex]::Replace($push, "^.*${S}${Q}?(--dry-run|-[A-Za-z]*n[A-Za-z]*)${E}.*", '', $opts, $limit)
    $push = [regex]::Replace($push, '[)"'']+[ \t]*$', '', $opts, $limit)

    if (Test-CoarseMatch $push "${pushed}${S}(${G}[ \t:+""'])?(refs/heads/)?(main|master|develop)${E}") {
        Respond-Deny "Direct push to a protected branch (main, master or develop) is blocked by branching policy. Open a PR into 'develop' (feature/fix branches) or use the /release skill (develop -> main)."
    }
    if (Test-CoarseMatch $Text "${W}gh${S}(${G}${S})?repo${S}+delete${E}") {
        Respond-Deny 'gh repo delete deletes a repository irreversibly. Blocked.'
    }
    $apis = [regex]::Matches($Text, "${W}gh${S}(${G}${S})?api${S}${G}", $opts, $limit)
    foreach ($m in $apis) {
        if ((Test-CoarseMatch $m.Value "(-X|--method)(${S}*|=)${Q}?[Dd][Ee][Ll][Ee][Tt][Ee]${E}") -and
            (Test-CoarseMatch $m.Value "(^|${S})${Q}?(https?://[^/\s]+/)?(api/v3/)?/*repos/[^/\s]+/[^/\s?""']+/*(\?\S*)?${Q}?${E}")) {
            Respond-Deny 'gh api DELETE on repos/<owner>/<repo> deletes the repository itself, irreversibly. Blocked.'
        }
    }

    if ($unresolved) { Respond-CoarseAsk $unresolvedWhat $Budget }

    if (Test-CoarseMatch $push "${pushed}${S}(${G}${S})?${Q}?(--force|--delete|-[A-Za-z]*[fd][A-Za-z]*|[+:]\S+)${E}") {
        Respond-CoarseAsk 'git push --force / --delete / +<ref> / :<ref>' $Budget
    }
    # No refspec: at most one word after the flags, or a last word that names
    # the current branch. The tokenized path resolves those; this one cannot.
    $flag = "((-o|--push-option|--repo|--receive-pack|--exec)${S}+\S+|-\S*)"
    if ((Test-CoarseMatch $push ("${pushed}(${S}+${flag})*(${S}+[^-\s]\S*)?(${S}+${flag})*${S}*" + '$')) -or
        (Test-CoarseMatch $push ("${S}${Q}?(HEAD|@)${S}*" + '$'))) {
        Respond-CoarseAsk 'git push without a refspec (the target is not known)' $Budget
    }

    $askArms = @(
        @('git reset --hard', "${git}reset${S}(${G}${S})?--hard${E}"),
        @('git checkout -f / --force / -- / .', "${git}checkout${S}(${G}${S})?(-f|--force|--|\./?)${E}"),
        @('git restore', "${git}restore${E}"),
        @('git switch -f / --force / --discard-changes', "${git}switch${S}(${G}${S})?(-f|--force|--discard-changes)${E}"),
        @('git clean -', "${git}clean${S}+-"),
        @('git stash drop / clear', "${git}stash${S}+(drop|clear)${E}"),
        @('rm -r', "${rmr}${E}"),
        @('find -delete / -exec rm', "${W}find${S}${G}${S}(-delete|-(exec|execdir|ok|okdir)${S}+(\S*/)?rm)${E}"),
        @('gh <group> delete', "${W}gh${S}(${G}${S})?[A-Za-z0-9-]+${S}+delete(-asset)?${E}"),
        @('gh api ... DELETE', "${W}gh${S}(${G}${S})?api${S}${G}[Dd][Ee][Ll][Ee][Tt][Ee]")
    )
    $all = ($askArms | ForEach-Object { '(' + $_[1] + ')' }) -join '|'
    if (-not (Test-CoarseMatch $Text $all)) { return }
    foreach ($arm in $askArms) {
        if (Test-CoarseMatch $Text $arm[1]) {
            Respond-CoarseAsk $arm[0] $Budget
        }
    }
}

function Split-Subcommands {
    param([string]$Cmd)

    $results = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[string]
    # Quote state to restore when a substitution closes: "$(cmd)" is parsed
    # unquoted inside and returns to the double-quoted string afterwards.
    $qstack = New-Object System.Collections.Generic.Stack[string]
    $hdWords = New-Object System.Collections.Generic.List[string]
    $hdTabs = New-Object System.Collections.Generic.List[bool]
    $buf = ''
    $quote = ''
    $depth = 0
    $i = 0
    $len = $Cmd.Length
    # The index right after the last unquoted `<` or `>` of a redirection. An
    # `&` or a `|` there belongs to the redirection (`2>&1`, `<&0`, `>|f`), and
    # an `&` right before `>` starts `&>` / `&>>` (#1033).
    $redirAt = -1

    function Flush([System.Collections.Generic.List[string]]$list, [string]$s) {
        $t = $s.Trim()
        if ($t.Length -gt 0) { [void]$list.Add($t) }
    }

    :scan while ($i -lt $len) {
        $ch = $Cmd[$i]
        $next = if ($i + 1 -lt $len) { $Cmd[$i + 1] } else { '' }

        if ($quote -eq "'") {
            $buf += $ch
            if ($ch -eq "'") { $quote = '' }
            $i++; continue
        }
        if ($quote -eq "`$'") {
            $buf += $ch
            if ($ch -eq '\' -and ($i -lt $len - 1)) { $buf += $next; $i += 2; continue }
            if ($ch -eq "'") { $quote = '' }
            $i++; continue
        }
        if ($quote -eq '"') {
            if ($ch -eq '\' -and ($i -lt $len - 1)) { $buf += "$ch$next"; $i += 2; continue }
            if ($ch -eq '"') { $buf += $ch; $quote = ''; $i++; continue }
            if ($ch -eq '$' -and $next -eq '(') {
                $buf += '$('
                $stack.Push($buf); $qstack.Push('"'); $buf = ''; $depth++
                $quote = ''
                $i += 2; continue
            }
            if ($ch -eq '`') {
                $buf += '`'
                $stack.Push($buf); $qstack.Push('"'); $buf = ''; $depth++
                $quote = '`'; $i++; continue
            }
            $buf += $ch; $i++; continue
        }
        if ($quote -eq '`') {
            if ($ch -eq '`') {
                Flush $results $buf
                # Swap the opener for the placeholder `$(...)` leaves; see
                # split_subcommands in lib/tokenize-shell.sh.
                $buf = $stack.Pop(); $buf = $buf.Substring(0, $buf.Length - 1) + '$() '; $depth--
                $quote = $qstack.Pop(); $i++; continue
            }
            $buf += $ch; $i++; continue
        }

        switch -CaseSensitive ($ch) {
            "'" { $buf += $ch; $quote = "'" }
            '"' { $buf += $ch; $quote = '"' }
            '\' {
                if ($i -lt $len - 1) { $buf += "$ch$next"; $i += 2; continue scan }
                $buf += $ch
            }
            '$' {
                if ($next -eq "'") { $buf += "`$'"; $quote = "`$'"; $i += 2; continue scan }
                if ($next -eq '(') {
                    $buf += '$('; $stack.Push($buf); $qstack.Push(''); $buf = ''; $depth++; $i += 2; continue scan
                }
                $buf += $ch
            }
            '<' {
                if ($next -eq '(') {
                    $buf += '<('; $stack.Push($buf); $qstack.Push(''); $buf = ''; $depth++; $i += 2; continue scan
                }
                if ($next -eq '<') {
                    # `<<<` here-string: the next token is an ordinary word.
                    # The operator becomes a word of its own (#1029); a file
                    # descriptor in front stays with it.
                    if (($i + 2 -lt $len) -and $Cmd[$i + 2] -eq '<') {
                        $buf += if ($i -gt 0 -and $Cmd[$i - 1] -match '[0-9]') { '<<< ' } else { ' <<< ' }
                        $i += 3; continue scan
                    }
                    # `<<` / `<<-` heredoc: record the delimiter; the body is
                    # consumed at the next unquoted newline.
                    $buf += '<<'; $i += 2
                    $hdTab = $false
                    if ($i -lt $len -and $Cmd[$i] -eq '-') { $buf += '-'; $hdTab = $true; $i++ }
                    while ($i -lt $len -and ($Cmd[$i] -eq ' ' -or $Cmd[$i] -eq "`t")) { $buf += $Cmd[$i]; $i++ }
                    $raw = ''
                    while ($i -lt $len -and -not (" `t`n;&|<>()".Contains($Cmd[$i]))) { $raw += $Cmd[$i]; $i++ }
                    $buf += $raw
                    $word = $raw.Replace("'", '').Replace('"', '').Replace('\', '')
                    if ($word) { $hdWords.Add($word); $hdTabs.Add($hdTab) }
                    continue scan
                }
                $buf += $ch
                $redirAt = $i + 1
            }
            '>' {
                if ($next -eq '(') {
                    $buf += '>('; $stack.Push($buf); $qstack.Push(''); $buf = ''; $depth++; $i += 2; continue scan
                }
                $buf += $ch
                $redirAt = $i + 1
            }
            "`n" {
                # Heredoc bodies are data: copy them line by line without
                # quote tracking (callers still inspect each line).
                $buf += $ch; $i++
                for ($k = 0; $k -lt $hdWords.Count; $k++) {
                    while ($i -lt $len) {
                        $nl = $Cmd.IndexOf("`n", $i)
                        $line = if ($nl -lt 0) { $Cmd.Substring($i) } else { $Cmd.Substring($i, $nl - $i) }
                        $buf += $line
                        $i += $line.Length
                        if ($i -lt $len) { $buf += "`n"; $i++ }
                        $cmp = if ($hdTabs[$k]) { $line.TrimStart("`t") } else { $line }
                        if ($cmp -ceq $hdWords[$k]) { break }
                    }
                }
                $hdWords.Clear(); $hdTabs.Clear()
                continue scan
            }
            '`' {
                $buf += '`'; $stack.Push($buf); $qstack.Push(''); $buf = ''; $depth++; $quote = '`'
            }
            ')' {
                if ($depth -gt 0) {
                    Flush $results $buf
                    $buf = $stack.Pop(); $buf += ') '; $depth--
                    $quote = $qstack.Pop(); $i++; continue scan
                }
                $buf += $ch
            }
            ';' {
                if ($depth -eq 0) { Flush $results $buf; $buf = ''; $i++; continue scan }
                $buf += $ch
            }
            '&' {
                if ($i -eq $redirAt -or $next -eq '>') { $buf += $ch; $i++; continue scan }
                if ($next -eq '&' -and $depth -eq 0) { Flush $results $buf; $buf = ''; $i += 2; continue scan }
                if ($depth -eq 0) { Flush $results $buf; $buf = ''; $i++; continue scan }
                $buf += $ch
            }
            '|' {
                if ($i -eq $redirAt) { $buf += $ch; $i++; continue scan }
                if ($next -eq '|' -and $depth -eq 0) { Flush $results $buf; $buf = ''; $i += 2; continue scan }
                if ($depth -eq 0) { Flush $results $buf; $buf = ''; $i++; continue scan }
                $buf += $ch
            }
            default { $buf += $ch }
        }
        $i++
    }
    while ($depth -gt 0) {
        Flush $results $buf
        $buf = $stack.Pop()
        [void]$qstack.Pop()
        $depth--
    }
    Flush $results $buf
    return $results
}

# Split emitted sub-commands on newlines, like the bash side's line reads.
function Split-Lines {
    param([string[]]$Items)
    foreach ($item in $Items) {
        foreach ($l in ($item -split "`n")) {
            $t = $l.TrimEnd("`r").Trim()
            if ($t.Length -gt 0) { $t }
        }
    }
}

function Flatten-Subcommands {
    param([string]$Cmd)
    $current = @(Split-Lines -Items @(Split-Subcommands -Cmd $Cmd))
    while ($true) {
        $next = New-Object System.Collections.Generic.List[string]
        $changed = $false
        foreach ($line in $current) {
            $sub = @(Split-Lines -Items @(Split-Subcommands -Cmd $line))
            if ($sub.Count -gt 1) { $changed = $true }
            foreach ($s in $sub) { [void]$next.Add($s) }
        }
        $current = @($next)
        if (-not $changed) { break }
    }
    return $current
}

# -Raw emits the words as written, quotes and all, so that a caller can tell
# '$X' from "$X" (#1029).
function Tokenize-Argv {
    param([string]$Sub, [switch]$Raw)

    # Pre-expand IFS substitutions to a space.
    $s = $Sub.Replace('${IFS}', ' ').Replace('$IFS', ' ')
    $tokens = New-Object System.Collections.Generic.List[string]
    $buf = ''
    $quote = ''
    $i = 0
    $len = $s.Length

    function Emit([System.Collections.Generic.List[string]]$list, [string]$t) {
        if ([string]::IsNullOrEmpty($t)) { return }
        if (-not $Raw -and $t.IndexOfAny([char[]]@("'", '"', '\')) -ge 0) { $t = Get-DequotedWord $t }
        [void]$list.Add($t)
    }

    :scan while ($i -lt $len) {
        $ch = $s[$i]
        $next = if ($i + 1 -lt $len) { $s[$i + 1] } else { '' }

        if ($quote -eq "'") {
            $buf += $ch
            if ($ch -eq "'") { $quote = '' }
            $i++; continue
        }
        if ($quote -eq '"') {
            if ($ch -eq '\' -and ($i -lt $len - 1)) { $buf += "$ch$next"; $i += 2; continue }
            $buf += $ch
            if ($ch -eq '"') { $quote = '' }
            $i++; continue
        }

        switch -CaseSensitive ($ch) {
            "'" { $buf += $ch; $quote = "'" }
            '"' { $buf += $ch; $quote = '"' }
            '\' {
                if ($i -lt $len - 1) { $buf += "$ch$next"; $i += 2; continue scan }
                $buf += $ch
            }
            ' '  { Emit $tokens $buf; $buf = '' }
            "`t" { Emit $tokens $buf; $buf = '' }
            "`n" { Emit $tokens $buf; $buf = '' }
            default { $buf += $ch }
        }
        $i++
    }
    Emit $tokens $buf
    return $tokens
}

function Skip-First {
    # The leading comma keeps a one-element result an array; PowerShell would
    # otherwise unroll it to a bare string and `$x[0]` would read a char.
    param([string[]]$Items, [int]$Count = 1)
    return ,@($Items | Select-Object -Skip $Count)
}

# The word Get-RealWords puts after the last one, which Strip-CompoundSyntax
# reads as the end of the command.
$script:RwEnd = [string][char]1 + 'dcg-end'

# Whether `(word)` at the head of the list is a subshell rather than the
# pattern of a case arm (#1034): only closers and redirections may follow a
# subshell; a case pattern is followed by its command. See one_word_subshell.
function Test-OneWordSubshell {
    param($List)
    $k = 1
    while ($k -lt $List.Count) {
        $w = $List[$k]
        if ($w -ceq $script:RwEnd) { return $true }
        if ($w -cmatch '^\)+$') { $k++; continue }
        $r = Get-Redirection -W $w
        if (-not $r.Kind) { return $false }
        $k += 1 + [int]$r.TakesNext
    }
    return $true
}

# Drops the shell grammar around a simple command: reserved words, grouping, a
# function head, a case pattern, and the `)` that closes a subshell; a one-word
# subshell `(bash)` keeps its word. `for` and `select` stay, because their
# words are data. See strip_compound_syntax.
function Strip-CompoundSyntax {
    param([string[]]$Tokens)
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($x in $Tokens) { $list.Add($x) }
    $opens = 0
    $closes = 0
    while ($list.Count -gt 0) {
        $t = $list[0]
        if ($t.StartsWith('$')) { break }
        if (@('if','then','elif','else','while','until','do','!','{','coproc') -ccontains $t) {
            $list.RemoveAt(0)
            continue
        }
        if ($t -ceq 'time') {
            # The keyword form; `time make` is for Strip-Wrappers.
            $n = if ($list.Count -gt 1) { $list[1] } else { '' }
            if ($n -ceq '-p') { $list.RemoveRange(0, 2); continue }
            if ($n -ceq '{' -or $n -ceq '!' -or $n.StartsWith('(')) { $list.RemoveAt(0); continue }
            break
        }
        if ($t -ceq 'function') {
            $list.RemoveRange(0, [Math]::Min(2, $list.Count))
            if ($list.Count -gt 0 -and $list[0] -ceq '()') { $list.RemoveAt(0) }
            continue
        }
        if ($t -ceq 'case') {
            if ($list.Count -lt 3 -or $list[2] -cne 'in') { break }
            $list.RemoveRange(0, 3)
            continue
        }
        # `name()`, or the placeholder of a substitution.
        if ($t.EndsWith('()')) {
            $list.RemoveAt(0)
            continue
        }
        if ($t.StartsWith('(') -and $t.EndsWith(')')) {
            if (Test-OneWordSubshell -List $list) {
                $opens++
                $closes++
                $list[0] = $t.Substring(1, $t.Length - 2)
            } else {
                # `(pattern)` of a case arm.
                $list.RemoveAt(0)
            }
            continue
        }
        if ($t.StartsWith('(')) {
            $opens++
            $t = $t.Substring(1)
            if ($t) { $list[0] = $t } else { $list.RemoveAt(0) }
            continue
        }
        if ($t.EndsWith(')')) {
            # A case pattern. A lone last word is the end of a subshell, which
            # the loop below handles.
            if ($list.Count -le 1) { break }
            $list.RemoveAt(0)
            continue
        }
        # `name () {`
        if ($list.Count -gt 1 -and $list[1] -ceq '()') {
            $list.RemoveRange(0, 2)
            continue
        }
        break
    }
    while ($list.Count -gt 0) {
        $last = $list.Count - 1
        $t = $list[$last]
        if (-not $t.EndsWith(')')) { break }
        # A balanced word is no closer: `$()`, `name()`, `(a)`.
        if (([regex]::Matches($t, '\)')).Count -le ([regex]::Matches($t, '\(')).Count) { break }
        $closes++
        $t = $t.Substring(0, $t.Length - 1)
        if ($t) { $list[$last] = $t } else { $list.RemoveAt($last) }
    }
    return [pscustomobject]@{ Tokens = $list.ToArray(); Opens = $opens; Closes = $closes }
}

# NAME=value, NAME+=value or NAME[i]=value. IFS does not count, so that
# Inspect-Argv sees it and refuses it.
function Test-AssignmentWord {
    param([string]$Word)
    return ($Word -cmatch '^[A-Za-z_][A-Za-z0-9_]*(\[[^\]]*\])?\+?=' -and $Word -cnotmatch '^IFS\+?=')
}

# Drops the leading flags from the list. $Values lists, between spaces, the flags
# that take the next word as a value. A short cluster reads like getopt: `-nu
# root` takes root for -u, and `-uroot` holds its own value.
function Skip-WrapperFlags {
    param($List, [string]$Values)
    while ($List.Count -gt 0) {
        $t = $List[0]
        if ($t -ceq '--') { $List.RemoveAt(0); return }
        if ($t -ceq '-' -or ($t.StartsWith('--') -and $t.Contains('='))) { $List.RemoveAt(0); continue }
        if ($t.StartsWith('--')) {
            $List.RemoveAt(0)
            if ($Values.Contains(" $t ") -and $List.Count -gt 0) { $List.RemoveAt(0) }
            continue
        }
        if ($t.StartsWith('-')) {
            $List.RemoveAt(0)
            for ($i = 1; $i -lt $t.Length; $i++) {
                if ($Values.Contains(" -$($t[$i]) ")) {
                    if ($i -eq $t.Length - 1 -and $List.Count -gt 0) { $List.RemoveAt(0) }
                    break
                }
            }
            continue
        }
        return
    }
}

# Known wrappers and the flags of each that take the next word as a value.
$script:WrapperValueFlags = [System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal)
foreach ($entry in @(
    @('sudo', ' -u -g -h -p -C -r -t -T -U -D -R --user --group --host --prompt --close-from --role --type --command-timeout --other-user --chdir --chroot '),
    @('doas', ' -u -g -h -p -C -r -t -T -U -D -R --user --group --host --prompt --close-from --role --type --command-timeout --other-user --chdir --chroot '),
    @('env', ' -u -C --unset --chdir '),
    @('command', ' '),
    @('builtin', ' '),
    @('nohup', ' '),
    @('chronic', ' '),
    @('unbuffer', ' '),
    @('setsid', ' '),
    @('nice', ' -n --adjustment '),
    @('ionice', ' -c -n -p --class --classdata --pid '),
    @('time', ' -o -f --output --format '),
    @('stdbuf', ' -i -o -e --input --output --error '),
    @('exec', ' -a '),
    @('timeout', ' -k -s --kill-after --signal '),
    @('gtimeout', ' -k -s --kill-after --signal '),
    @('caffeinate', ' -t -w '),
    @('xargs', ' -I -L -n -P -s -E -d -a --replace --max-lines --max-args --max-procs --max-chars --eof --delimiter --arg-file '),
    @('parallel', ' -j -P -a -S --jobs --arg-file --sshlogin --delay --timeout '),
    @('watch', ' -n --interval ')
)) { $script:WrapperValueFlags[$entry[0]] = $entry[1] }

# Drops what stands in front of the real command: assignments, redirections, and
# known wrappers with their own flags, in any number and order. Only the words in
# front go, so it is safe to run this twice. xargs and parallel run the command
# once per input, which $script:EachInput records. watch and env -S run a string,
# so it becomes a shell payload. See strip_wrappers.
function Strip-Wrappers {
    param([string[]]$Tokens)
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($x in $Tokens) { $list.Add($x) }
    while ($list.Count -gt 0) {
        $t = $list[0]
        if (Test-AssignmentWord $t) { $list.RemoveAt(0); continue }
        # A redirection whose target is the next word takes two words, so that
        # `>& f rm -rf ~` and `<< EOF rm -rf ~` reach the inspectors as rm
        # (#1033). `>&-` holds its target.
        if ($t -cmatch '^([0-9]?(<|>|>>|<<<|<&|>&|>\||<>|<<|<<-)|&>|&>>)$') { $list.RemoveRange(0, [Math]::Min(2, $list.Count)); continue }
        if ($t -cmatch '^([0-9]?[<>]|&>)') { $list.RemoveAt(0); continue }
        $name = $t -replace '^.*[\\/]', ''
        if (-not $script:WrapperValueFlags.ContainsKey($name)) { break }
        if ($name -ceq 'command') {
            # `command -v rm` only looks the name up.
            $lookup = $false
            for ($k = 1; $k -lt $list.Count; $k++) {
                if ($list[$k] -cmatch '^-.*[vV]') { $lookup = $true; break }
                if (-not $list[$k].StartsWith('-')) { break }
            }
            if ($lookup) { break }
        }
        $list.RemoveAt(0)
        Skip-WrapperFlags -List $list -Values $script:WrapperValueFlags[$name]
        $asPayload = ($name -ceq 'watch' -and $list.Count -gt 0) -or
            # `env -S 'rm -rf ~'`: a command name holds no space.
            ($name -ceq 'env' -and $list.Count -gt 0 -and $list[0].Contains(' '))
        if ($asPayload) {
            $joined = $list -join ' '
            $list.Clear()
            $list.Add('sh'); $list.Add('-c'); $list.Add($joined)
        } elseif (($name -ceq 'timeout' -or $name -ceq 'gtimeout') -and $list.Count -gt 0) {
            # The duration.
            $list.RemoveAt(0)
        } elseif ($name -ceq 'xargs' -or $name -ceq 'parallel') {
            $script:EachInput = $true
        }
    }
    return [pscustomobject]@{ Tokens = $list.ToArray() }
}

function New-Verdict {
    param([string]$D, [string]$R = '', $M = $null)
    # M: the remedy of an ask (#1094); $null when it is still to be looked up
    # with Get-DcgRemedy, '' when the ask has none.
    return @{ D = $D; R = $R; M = $M }
}

# The remedy of one ask reason, or '' when the ask has none (#1094). The same
# table as dcg_remedy in dangerous-command-guard.sh, which explains it.
function Get-DcgRemedy {
    param([string]$Reason)
    if ($Reason -clike 'Input of * bytes exceeds the tokenizer budget*') {
        return 'Run the commands as separate, shorter Bash calls, each below the tokenizer budget, so that each is inspected in full. Long data can go to a file through the Write tool; do not move the commands themselves into a script and run it, because a script is not inspected.'
    }
    if ($Reason.StartsWith('git ', [StringComparison]::Ordinal) -and $Reason.Contains(' discards uncommitted changes, and the work tree at ') -and $Reason.EndsWith('; they cannot be recovered afterwards. Confirm to proceed, or commit or stash them first.', [StringComparison]::Ordinal)) {
        return 'Save the changes first with git stash push --include-untracked (or commit them) in that work tree, then run the same command again: on a clean work tree it is allowed, and git stash list keeps the changes recoverable.'
    }
    if ($Reason.StartsWith('git ', [StringComparison]::Ordinal) -and $Reason.EndsWith(' discards uncommitted changes, and the work tree it targets cannot be determined statically. Confirm to proceed.', [StringComparison]::Ordinal)) {
        return 'Name the work tree with a literal path, as git -C <path> or after cd <path>, with no variable or substitution and without --git-dir or --work-tree, then run the command again so that the work tree can be checked.'
    }
    switch -CaseSensitive ($Reason) {
        'git clean -f permanently deletes untracked files, which git history cannot restore. Confirm to proceed, or preview with git clean -n.' {
            return 'List what it would delete with git clean -n and the same other flags. Then set those files aside with git stash push --include-untracked (add --all when the command has -x), which keeps them recoverable, or delete the listed paths by name with rm.'
        }
        'git push --force overwrites remote history that other clones may depend on; prefer --force-with-lease. Confirm to proceed.' {
            return 'Push with --force-with-lease instead of --force, -f or a + refspec, to the same remote and branch: it refuses to overwrite remote commits this clone has not seen.'
        }
        'find -delete removes every match permanently. Confirm to proceed, or run the same find with -print first.' {
            return 'Run the same find without -delete to list the matches, check them, then remove them by name with rm.'
        }
        'rm through xargs, parallel or find -exec removes every input permanently. Confirm to proceed, or list the inputs first.' {
            return 'Run the command that produces the inputs on its own to list them, check them, then remove them by name with rm.'
        }
    }
    if ($Reason.StartsWith('The command name comes from ', [StringComparison]::Ordinal)) {
        return 'Find out what the command name stands for (for example with echo or command -v), then run the command again with the name written literally, so that it can be inspected.'
    }
    if ($Reason.StartsWith('A download reaches a command name that cannot be resolved (', [StringComparison]::Ordinal)) {
        return 'Write the receiving command name literally instead of a variable or substitution, so that it can be inspected; a download piped to a shell or an interpreter stays refused.'
    }
    if ($Reason.StartsWith('The text that ', [StringComparison]::Ordinal) -and $Reason.EndsWith(' reads as commands on standard input holds an expansion, an escape or a printf format that cannot be inspected statically. Confirm to proceed.', [StringComparison]::Ordinal)) {
        return "Run those commands directly, or pass them as literal text (bash -c '<commands>'), instead of through an expansion, an escape or a printf format, so that they can be inspected."
    }
    return ''
}

# Add-AskVerdict: collect an ask once in $Asks and its remedy in $Remedies, as
# add_ask does; $State.Unremedied becomes $true when an ask has none.
function Add-AskVerdict {
    param($Asks, $Remedies, $State, $Verdict)
    if ($Asks.Contains($Verdict.R)) { return }
    $Asks.Add($Verdict.R)
    $m = if ($null -ne $Verdict.M) { [string]$Verdict.M } else { Get-DcgRemedy $Verdict.R }
    if (-not $m) { $State.Unremedied = $true }
    elseif (-not $Remedies.Contains($m)) { $Remedies.Add($m) }
}

# --- Path and work tree helpers ----------------------------------------------

function Test-AbsolutePath {
    param([string]$P)
    return ($P.StartsWith('/') -or $P.StartsWith('\\') -or $P -match '^[A-Za-z]:[\\/]')
}

# The directory <P> names when it runs from <Base>; '' when that cannot be
# known statically (a variable, a substitution, a glob, `cd -`, no base).
function Resolve-Dir {
    param([string]$Base, [string]$P)
    if ([string]::IsNullOrEmpty($P) -or $P -eq '-' -or $P -match '[$`*?]') { return '' }
    if ($P -eq '~') { return $HOME }
    if ($P.StartsWith('~/')) { return (Join-Path $HOME $P.Substring(2)) }
    if (Test-AbsolutePath $P) { return $P }
    if ([string]::IsNullOrEmpty($Base)) { return '' }
    return (Join-Path $Base $P)
}

# Lexically normalize a relative path: '' for the start directory itself,
# leading '..' segments kept ("a/../.." gives "..").
function Normalize-Rel {
    param([string]$Path)
    $stack = New-Object System.Collections.Generic.List[string]
    foreach ($seg in ($Path -split '[\\/]')) {
        if ($seg -eq '' -or $seg -eq '.') { continue }
        if ($seg -eq '..') {
            if ($stack.Count -gt 0 -and $stack[$stack.Count - 1] -ne '..') { $stack.RemoveAt($stack.Count - 1) }
            else { $stack.Add('..') }
            continue
        }
        $stack.Add($seg)
    }
    return ($stack -join '/')
}

# '' (the directory itself) or only '..' segments (one of its ancestors).
function Test-DirOrAncestor {
    param([string]$N)
    return ($N -eq '' -or $N -match '^\.\.(/\.\.)*$')
}

# The root of an absolute path and the rest after it, with '/' separators:
# '/', a drive ('C:/') or a network share ('\\server\share\', written with
# backslashes so that it reads as a share on every platform). A path that
# starts with '\\', or with '//' on Windows, names a share.
function Split-AbsRoot {
    param([string]$P)
    $q = $P.Replace('\', '/')
    if ($q -match '^([A-Za-z]):/') {
        return @(($Matches[1].ToUpperInvariant() + ':/'), $q.Substring(3))
    }
    if ($P.StartsWith('\\') -or ($IsWindows -and $q.StartsWith('//'))) {
        $segs = @($q.Split('/') | Where-Object { $_ -ne '' })
        $root = '\\' + (@($segs | Select-Object -First 2) -join '\') + '\'
        return @($root, (@($segs | Select-Object -Skip 2) -join '/'))
    }
    return @('/', $q)
}

# Lexically normalize an absolute path; '..' stops at the root (#1027).
function Normalize-Abs {
    param([string]$P)
    $root, $rest = Split-AbsRoot $P
    $segs = @((Normalize-Rel $rest) -split '/' | Where-Object { $_ -ne '' -and $_ -ne '..' })
    return ($root + ($segs -join '/'))
}

# The directory <Dir> reaches with every symbolic link and junction resolved,
# '..' taken after the link it follows; $null when it does not exist.
function Resolve-PhysicalDir {
    param([string]$Dir)
    $root, $rest = Split-AbsRoot $Dir
    $stack = New-Object System.Collections.Generic.List[string]
    $queue = New-Object System.Collections.Generic.List[string]
    foreach ($s in $rest.Split('/')) { $queue.Add($s) }
    $hops = 0
    while ($queue.Count -gt 0) {
        $seg = $queue[0]
        $queue.RemoveAt(0)
        if ($seg -eq '' -or $seg -eq '.') { continue }
        if ($seg -eq '..') {
            if ($stack.Count -gt 0) { $stack.RemoveAt($stack.Count - 1) }
            continue
        }
        $next = $root + ((@($stack) + $seg) -join '/')
        $item = Get-Item -LiteralPath $next -Force -ErrorAction Ignore
        if ($null -eq $item) { return $null }
        $target = if ($item.LinkType) { [string](@($item.Target)[0]) } else { '' }
        if ($target) {
            $hops++
            if ($hops -gt 40) { return $null }
            $parts = $target.Replace('\', '/').Split('/')
            if (Test-AbsolutePath $target) {
                $root, $trest = Split-AbsRoot $target
                $parts = $trest.Split('/')
                $stack.Clear()
            }
            $queue.InsertRange(0, [string[]]$parts)
            continue
        }
        if (-not $item.PSIsContainer) { return $null }
        $stack.Add($seg)
    }
    return ($root + ($stack -join '/'))
}

# The path rm reaches; $null when it does not exist. rm removes a link
# itself, so the last component is resolved only when a separator, '.' or '..'
# ends the path.
function Resolve-PhysicalPath {
    param([string]$P)
    $q = $P.Replace('\', '/')
    if ($q.EndsWith('/') -or $q.EndsWith('/.') -or $q.EndsWith('/..')) { return (Resolve-PhysicalDir $P) }
    $root, $rest = Split-AbsRoot $P
    $i = $rest.LastIndexOf('/')
    $parent = if ($i -lt 0) { $root } else { $root + $rest.Substring(0, $i) }
    $base = $rest.Substring($i + 1)
    $dir = Resolve-PhysicalDir $parent
    if ($null -eq $dir) { return $null }
    $full = if ($dir.EndsWith('/') -or $dir.EndsWith('\')) { $dir + $base } else { $dir + '/' + $base }
    if ($null -eq (Get-Item -LiteralPath $full -Force -ErrorAction Ignore)) { return $null }
    return $full
}

# What a normalized absolute path is when a recursive delete of it is denied:
# a root, a top-level directory (on macOS also /private/<dir>, which /tmp,
# /var and /etc point to), a home directory, or a parent of $HOME; $null
# otherwise. Drive and share paths compare without case.
function Get-AbsDenyKind {
    param([string]$N)
    $root, $rest = Split-AbsRoot $N
    $segs = @($rest.Split('/') | Where-Object { $_ -ne '' })
    $unix = ($root -eq '/')
    if ($segs.Count -eq 0) {
        if ($root.StartsWith('\\')) { return 'the root of a network share' }
        return 'the root directory'
    }
    if ($segs.Count -eq 1) { return 'a top-level directory' }
    if ($segs.Count -eq 2) {
        if ($unix -and $segs[0] -ceq 'private') { return 'a top-level directory' }
        if ($unix -and ($segs[0] -ceq 'Users' -or $segs[0] -ceq 'home')) { return 'a home directory' }
        if ($root -match '^[A-Za-z]:/$' -and $segs[0] -ieq 'Users') { return 'a home directory' }
    }
    if ($HOME -and (Test-AbsolutePath $HOME)) {
        $h = Normalize-Abs $HOME
        $cmp = if ($unix) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
        if ([string]::Equals($N, $h, $cmp)) { return 'a home directory' }
        if ($h.StartsWith($N + '/', $cmp)) { return 'a parent of the home directory' }
    }
    return $null
}

# The session temp roots, a path below which may be removed recursively
# (#1027). Each root is listed lexically and resolved. A root that is itself in
# the deny tier, such as TMPDIR=/tmp, is left out.
$script:TempRoots = $null
function Add-TempRoot {
    param([string]$R)
    if ([string]::IsNullOrEmpty($R) -or -not (Test-AbsolutePath $R)) { return }
    $n = Normalize-Abs $R
    if ($null -ne (Get-AbsDenyKind $n)) { return }
    $script:TempRoots.Add($n)
    $p = Resolve-PhysicalDir $n
    if ($p) { $script:TempRoots.Add($p) }
}
function Get-TempRoots {
    if ($null -ne $script:TempRoots) { return }
    $script:TempRoots = New-Object System.Collections.Generic.List[string]
    if (-not $IsWindows) {
        $uid = try { [string](& id -u 2>$null) } catch { '' }
        if ($uid -match '^[0-9]+$') {
            Add-TempRoot "/tmp/claude-$uid"
            Add-TempRoot "/private/tmp/claude-$uid"
        }
    }
    Add-TempRoot $env:TMPDIR
    Add-TempRoot ([System.IO.Path]::GetTempPath())
    if ($IsMacOS) {
        $darwin = try { [string](& getconf DARWIN_USER_TEMP_DIR 2>$null) } catch { '' }
        Add-TempRoot $darwin
    }
}

# A path strictly below a session temp root.
function Test-UnderTempRoot {
    param([string]$P)
    Get-TempRoots
    foreach ($r in $script:TempRoots) {
        $cmp = if ($r.StartsWith('/')) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
        if ($P.Length -gt $r.Length + 1 -and $P.StartsWith($r + '/', $cmp)) { return $true }
    }
    return $false
}

# The decision on a recursive delete of an absolute path (#1027): deny for the
# deny tier, by its spelling or by the path it resolves to; allow below a
# session temp root when the resolved path stays there too; ask otherwise.
function Inspect-AbsTarget {
    param([string]$T, [string]$Abs)
    $lex = Normalize-Abs $Abs
    $real = Resolve-PhysicalPath $Abs
    foreach ($shown in @($lex, $real)) {
        if (-not $shown) { continue }
        $kind = Get-AbsDenyKind $shown
        if ($kind) {
            $what = if ($T.Replace('\', '/') -ceq $shown.Replace('\', '/')) { "'$T'" } else { "'$T' is '$shown'" }
            return (New-Verdict 'deny' "Dangerous recursive delete of $kind blocked for safety: $what")
        }
    }
    if ((Test-UnderTempRoot $lex) -and (-not $real -or (Test-UnderTempRoot $real))) {
        return (New-Verdict 'allow')
    }
    return (New-Verdict 'ask' "Recursive delete of '$T' cannot be undone, and the path is not inside a session temp directory. Confirm to proceed.")
}

function Get-WorktreeState {
    param([string]$Dir)
    if ([string]::IsNullOrEmpty($Dir) -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return 'unknown' }
    try {
        $out = & git -C $Dir --no-optional-locks status --porcelain 2>$null
        if ($LASTEXITCODE -ne 0) { return 'norepo' }
    } catch { return 'norepo' }
    if ((@($out) -join '').Length -gt 0) { return 'dirty' }
    return 'clean'
}

function Ask-IfDirty {
    param([string]$Dir, [string]$What)
    switch (Get-WorktreeState -Dir $Dir) {
        'dirty' {
            return (New-Verdict 'ask' "$What, and the work tree at $Dir has some; they cannot be recovered afterwards. Confirm to proceed, or commit or stash them first.")
        }
        'unknown' {
            return (New-Verdict 'ask' "$What, and the work tree it targets cannot be determined statically. Confirm to proceed.")
        }
    }
    return (New-Verdict 'allow')
}

# --- Command inspectors --------------------------------------------------------

function Inspect-Rm {
    param([string[]]$Tokens, [string]$Cwd)
    $hasRecursive = $false
    $endOpts = $false
    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($t in (Skip-First $Tokens)) {
        if (-not $endOpts) {
            if ($t -ceq '--') { $endOpts = $true; continue }
            if ($t -ceq '--recursive') { $hasRecursive = $true; continue }
            if ($t.StartsWith('--')) { continue }
            if ($t.StartsWith('-')) {
                if ($t -cmatch '[rR]') { $hasRecursive = $true }
                continue
            }
        }
        $targets.Add($t)
    }
    if (-not $hasRecursive) { return (New-Verdict 'allow') }

    # An absolute path, or one through ~ or $HOME (#1027): deny the root, a
    # top-level directory and a home directory; allow a path below a session
    # temp root; ask for any other. A deny of any target wins over an ask.
    $asked = $null
    foreach ($t in $targets) {
        if ($t -eq '~' -or $t -ceq '$HOME' -or $t -ceq '${HOME}') {
            return (New-Verdict 'deny' "Dangerous recursive delete of the home directory blocked for safety: '$t'")
        }
        if ($t.StartsWith('~/') -or $t.StartsWith('$HOME/') -or $t.StartsWith('${HOME}/')) {
            if ([string]::IsNullOrEmpty($HOME)) {
                return (New-Verdict 'deny' "Dangerous recursive delete of the home directory blocked for safety: '$t'")
            }
            $abs = $HOME + '/' + $t.Substring($t.IndexOf('/') + 1)
        } elseif (Test-AbsolutePath $t) {
            $abs = $t
        } else {
            continue
        }
        $r = Inspect-AbsTarget -T $t -Abs $abs
        if ($r.D -eq 'deny') { return $r }
        if ($r.D -eq 'ask' -and $null -eq $asked) { $asked = $r }
    }
    if ($null -ne $asked) { return $asked }

    # Ask: the current directory, a parent, a glob over either, .git, or a
    # path that resolves outside the repository work tree.
    $repo = 'unchecked'
    $prefix = ''
    foreach ($t in $targets) {
        if ($t -match '[$`]' -or $t.StartsWith('~') -or (Test-AbsolutePath $t)) { continue }
        $n = Normalize-Rel $t
        $base = ($n -split '/')[-1]
        $parent = if ($n.Contains('/')) { $n.Substring(0, $n.LastIndexOf('/')) } else { '' }
        $glob = ($base -ceq '*' -or $base -ceq '.*')
        if ((Test-DirOrAncestor $n) -or $base -ceq '.git' -or ($glob -and (Test-DirOrAncestor $parent))) {
            return (New-Verdict 'ask' "Recursive delete of '$t' (the current directory, a parent, a glob over one of them, or .git) cannot be undone. Confirm to proceed.")
        }
        if ($repo -eq 'unchecked') {
            $repo = 'no'
            if (-not [string]::IsNullOrEmpty($Cwd) -and (Test-Path -LiteralPath $Cwd -PathType Container)) {
                try {
                    $info = @(& git -C $Cwd rev-parse --is-inside-work-tree --show-prefix 2>$null)
                    if ($LASTEXITCODE -eq 0 -and $info.Count -gt 0 -and $info[0] -eq 'true') {
                        $repo = 'yes'
                        $prefix = if ($info.Count -gt 1) { [string]$info[1] } else { '' }
                    }
                } catch {}
            }
        }
        if ($repo -ne 'yes') { continue }
        $n = Normalize-Rel ($prefix + $t)
        if ($n -eq '' -or $n -eq '..' -or $n.StartsWith('../')) {
            return (New-Verdict 'ask' "Recursive delete of '$t' reaches the repository top level or outside the work tree and cannot be undone. Confirm to proceed.")
        }
    }
    return (New-Verdict 'allow')
}

function Inspect-Chmod {
    param([string[]]$Tokens)
    foreach ($t in (Skip-First $Tokens)) {
        if ($t -match '^0?777$') {
            return (New-Verdict 'deny' 'Dangerous permission change (777/a+rwx) blocked for security')
        }
        if ($t -match '^[246][0-9][0-9][0-9]$') {
            return (New-Verdict 'deny' 'Dangerous permission change (setuid/setgid bit) blocked for security')
        }
        if ($t -ceq 'a+rwx' -or $t -clike '*+rwx') {
            return (New-Verdict 'deny' 'Dangerous permission change (777/a+rwx) blocked for security')
        }
        if ($t -clike '*+s') {
            return (New-Verdict 'deny' 'Dangerous permission change (setuid/setgid bit) blocked for security')
        }
    }
    return (New-Verdict 'allow')
}

function Inspect-Find {
    param([string[]]$Tokens, [int]$Depth, [string]$Cwd, $Vars = $null)
    $rest = Skip-First $Tokens
    $i = 0
    while ($i -lt $rest.Count) {
        $t = $rest[$i]
        $i++
        if ($t -ceq '-delete') {
            return (New-Verdict 'ask' 'find -delete removes every match permanently. Confirm to proceed, or run the same find with -print first.')
        }
        if (@('-exec','-execdir','-ok','-okdir') -ccontains $t) {
            $execArgv = [System.Collections.Generic.List[string]]::new()
            while ($i -lt $rest.Count) {
                $t = $rest[$i]
                $i++
                if ($t -ceq ';' -or $t -ceq '+') { break }
                $execArgv.Add($t)
            }
            $saved = $script:EachInput
            $script:EachInput = $true
            $r = Inspect-Argv -Tokens $execArgv.ToArray() -Depth $Depth -Cwd $Cwd -Vars $Vars
            $script:EachInput = $saved
            if ($r.D -ne 'allow') { return $r }
        }
    }
    return (New-Verdict 'allow')
}

function Get-PushDefaultTarget {
    param([string]$Dir)
    if ([string]::IsNullOrEmpty($Dir) -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return '' }
    try {
        $up = [string](& git -C $Dir rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>$null)
        if ($LASTEXITCODE -eq 0 -and $up) {
            return ($up -replace '^[^/]*/', '')
        }
        $head = [string](& git -C $Dir rev-parse --abbrev-ref HEAD 2>$null)
        if ($LASTEXITCODE -eq 0) { return $head }
    } catch {}
    return ''
}

function Inspect-GitPush {
    param([string[]]$Args0, [string]$Dir)
    $force = $false; $delete = $false; $dry = $false; $skipValue = $false
    $pos = New-Object System.Collections.Generic.List[string]
    foreach ($t in $Args0) {
        if ($skipValue) { $skipValue = $false; continue }
        if ($t -ceq '--force') { $force = $true; continue }
        if ($t -ceq '--delete') { $delete = $true; continue }
        if ($t -ceq '--dry-run') { $dry = $true; continue }
        if (@('--repo','--push-option','--receive-pack','--exec','-o') -ccontains $t) { $skipValue = $true; continue }
        if ($t.StartsWith('--')) { continue }   # includes --force-with-lease / --force-if-includes
        if ($t.StartsWith('-')) {
            if ($t.Contains('f')) { $force = $true }
            if ($t.Contains('d')) { $delete = $true }
            if ($t.Contains('n')) { $dry = $true }
            continue
        }
        $pos.Add($t)
    }
    # A dry run updates nothing (push-target-guard, #782).
    if ($dry) { return (New-Verdict 'allow') }

    $dsts = New-Object System.Collections.Generic.List[string]
    if ($pos.Count -le 1) {
        $d = Get-PushDefaultTarget -Dir $Dir
        if ($d) { $dsts.Add($d) }
    } else {
        foreach ($spec in ($pos | Select-Object -Skip 1)) {
            if ($spec.StartsWith('+')) { $force = $true; $spec = $spec.Substring(1) }
            if ($spec.StartsWith(':')) { $delete = $true }
            $dst = ($spec -split ':')[-1]
            if ($dst -ceq 'HEAD' -and -not [string]::IsNullOrEmpty($Dir) -and (Test-Path -LiteralPath $Dir -PathType Container)) {
                try { $dst = [string](& git -C $Dir rev-parse --abbrev-ref HEAD 2>$null) } catch {}
            }
            $dsts.Add($dst)
        }
    }
    foreach ($dst in $dsts) {
        $d = $dst -replace '^refs/heads/', ''
        if (@('main','master','develop') -ccontains $d) {
            return (New-Verdict 'deny' "Direct push to protected branch '$d' is blocked by branching policy. Open a PR into 'develop' (feature/fix branches) or use the /release skill (develop -> main). If you must, push from a work branch instead.")
        }
    }
    $reasons = @()
    if ($force) { $reasons += 'git push --force overwrites remote history that other clones may depend on; prefer --force-with-lease' }
    if ($delete) { $reasons += 'git push --delete (or <remote> :<ref>) deletes a remote ref' }
    if ($reasons.Count -gt 0) { return (New-Verdict 'ask' (($reasons -join '; ') + '. Confirm to proceed.')) }
    return (New-Verdict 'allow')
}

function Inspect-Git {
    param([string[]]$Tokens, [string]$Cwd)
    $rest = Skip-First $Tokens
    $dir = $Cwd
    # Global options before the subcommand; see the bash twin.
    while ($rest.Count -gt 0) {
        $o = $rest[0]
        if ($o -ceq '-C') {
            if ($rest.Count -lt 2) { return (New-Verdict 'allow') }
            $dir = Resolve-Dir -Base $dir -P $rest[1]; $rest = Skip-First $rest 2; continue
        }
        if ($o -ceq '--git-dir' -or $o -ceq '--work-tree') {
            $dir = ''
            if ($rest.Count -lt 2) { return (New-Verdict 'allow') }
            $rest = Skip-First $rest 2; continue
        }
        if ($o.StartsWith('--git-dir=') -or $o.StartsWith('--work-tree=')) { $dir = ''; $rest = Skip-First $rest; continue }
        if (@('-c','--namespace','--super-prefix') -ccontains $o) {
            if ($rest.Count -lt 2) { return (New-Verdict 'allow') }
            $rest = Skip-First $rest 2; continue
        }
        if ($o.StartsWith('-')) { $rest = Skip-First $rest; continue }
        break
    }
    if ($rest.Count -eq 0) { return (New-Verdict 'allow') }
    $sub = $rest[0]
    $a = Skip-First $rest
    switch -CaseSensitive ($sub) {
        'reset' {
            if ($a -ccontains '--hard') { return (Ask-IfDirty -Dir $dir -What 'git reset --hard discards uncommitted changes') }
        }
        'checkout' {
            for ($k = 0; $k -lt $a.Count; $k++) {
                $t = $a[$k]
                if (@('-f','--force','.','./') -ccontains $t) {
                    return (Ask-IfDirty -Dir $dir -What "git checkout $t discards uncommitted changes")
                }
                if ($t -ceq '--' -and $k -lt $a.Count - 1) {
                    return (Ask-IfDirty -Dir $dir -What 'git checkout -- <path> discards uncommitted changes')
                }
            }
        }
        'switch' {
            # -C / --force-create only moves a branch ref (kept by the reflog);
            # -m merges the local changes instead of dropping them.
            foreach ($t in $a) {
                if (@('-f','--force','--discard-changes') -ccontains $t) {
                    return (Ask-IfDirty -Dir $dir -What "git switch $t discards uncommitted changes")
                }
            }
        }
        'restore' {
            $staged = $false; $worktree = $false
            foreach ($t in $a) {
                if ($t -ceq '--staged') { $staged = $true; continue }
                if ($t -ceq '--worktree') { $worktree = $true; continue }
                if ($t.StartsWith('--')) { continue }
                if ($t.StartsWith('-')) {
                    if ($t.Contains('S')) { $staged = $true }
                    if ($t.Contains('W')) { $worktree = $true }
                }
            }
            if ($staged -and -not $worktree) { return (New-Verdict 'allow') }
            return (Ask-IfDirty -Dir $dir -What 'git restore without --staged discards uncommitted changes')
        }
        'clean' {
            $force = $false; $dry = $false
            foreach ($t in $a) {
                if ($t -ceq '--force') { $force = $true; continue }
                if ($t -ceq '--dry-run') { $dry = $true; continue }
                if ($t.StartsWith('--')) { continue }
                if ($t.StartsWith('-')) {
                    if ($t.Contains('f')) { $force = $true }
                    if ($t.Contains('n')) { $dry = $true }
                }
            }
            if ($force -and -not $dry) {
                return (New-Verdict 'ask' 'git clean -f permanently deletes untracked files, which git history cannot restore. Confirm to proceed, or preview with git clean -n.')
            }
        }
        'stash' {
            foreach ($t in $a) {
                if ($t.StartsWith('-')) { continue }
                if ($t -ceq 'drop' -or $t -ceq 'clear') {
                    return (New-Verdict 'ask' "git stash $t permanently discards stashed changes. Confirm to proceed.")
                }
                break
            }
        }
        'push' { return (Inspect-GitPush -Args0 $a -Dir $dir) }
    }
    return (New-Verdict 'allow')
}

function Inspect-Gh {
    param([string[]]$Tokens)
    $pos = New-Object System.Collections.Generic.List[string]
    $method = ''
    $expect = ''
    $valueFlags = @('-R','--repo','-H','--header','-f','-F','--field','--raw-field','--input','-q','--jq','-t','--template','--hostname','-p','--preview','--cache')
    foreach ($t in (Skip-First $Tokens)) {
        if ($expect) {
            if ($expect -eq 'method') { $method = $t }
            $expect = ''
            continue
        }
        if ($t -ceq '-X' -or $t -ceq '--method') { $expect = 'method'; continue }
        if ($t.StartsWith('--method=')) { $method = $t.Substring(9); continue }
        if ($t.StartsWith('-X')) { $method = $t.Substring(2); continue }
        if ($valueFlags -ccontains $t) { $expect = 'value'; continue }
        if ($t.StartsWith('-')) { continue }
        $pos.Add($t)
    }
    $group = if ($pos.Count -gt 0) { $pos[0] } else { '' }
    $verb = if ($pos.Count -gt 1) { $pos[1] } else { '' }

    if ($group -ceq 'api') {
        if ($method -ine 'DELETE') { return (New-Verdict 'allow') }
        $ep = $verb -replace '^https?://[^/]+/', '' -replace '^api/v3/', '' -replace '^/+', '' -replace '\?.*$', '' -replace '/+$', ''
        if ($ep -match '^repos/[^/]+/[^/]+$') {
            return (New-Verdict 'deny' "gh api DELETE on $ep deletes the repository itself, irreversibly. Blocked.")
        }
        return (New-Verdict 'ask' "gh api DELETE $ep irreversibly deletes a GitHub resource. Confirm to proceed.")
    }
    if ($group -ceq 'repo' -and $verb -ceq 'delete') {
        return (New-Verdict 'deny' 'gh repo delete deletes a repository irreversibly. Blocked.')
    }
    if ($verb -ceq 'delete' -or $verb -ceq 'delete-asset') {
        return (New-Verdict 'ask' "gh $group $verb irreversibly deletes a GitHub resource. Confirm to proceed.")
    }
    return (New-Verdict 'allow')
}

# $false when a quote (single, double or $'...') is left open.
function Test-QuotesBalanced {
    param([string]$S)
    $q = ''
    for ($i = 0; $i -lt $S.Length; $i++) {
        $ch = $S[$i]
        $next = if ($i + 1 -lt $S.Length) { $S[$i + 1] } else { '' }
        if ($q -eq "'") {
            if ($ch -eq "'") { $q = '' }
        } elseif ($q -eq '"' -or $q -eq "`$'") {
            if ($ch -eq '\') { $i++ }
            elseif ($q -eq '"' -and $ch -eq '"') { $q = '' }
            elseif ($q -ne '"' -and $ch -eq "'") { $q = '' }
        } else {
            if ($ch -eq '\') { $i++ }
            elseif ($ch -eq '$' -and $next -eq "'") { $q = "`$'"; $i++ }
            elseif ($ch -eq "'" -or $ch -eq '"') { $q = [string]$ch }
        }
    }
    return ($q -eq '')
}

function Inspect-Payload {
    param([string]$Label, [string]$Payload, [int]$Depth, [string]$Cwd)
    if ($Depth -ge $script:MaxPayloadDepth) {
        return (New-Verdict 'deny' "Inline shell payload ($Label) nested deeper than $($script:MaxPayloadDepth) levels blocked: not statically inspectable")
    }
    if (-not (Test-QuotesBalanced $Payload)) {
        return (New-Verdict 'deny' "Inline shell payload ($Label) has unbalanced quotes and cannot be inspected; blocked (fail-closed)")
    }
    return (Inspect-Command -Cmd $Payload -Depth ($Depth + 1) -Cwd $Cwd)
}

function Inspect-InlineShell {
    param([string[]]$Tokens, [int]$Depth, [string]$Cwd)
    $sh = $Tokens[0]
    $hasC = $false
    $skip = $false
    foreach ($t in (Skip-First $Tokens)) {
        if ($skip) { $skip = $false; continue }
        if (@('-o','+o','-O','+O','--rcfile','--init-file') -ccontains $t) { $skip = $true; continue }
        if ($t.StartsWith('--')) { continue }
        if ($t.StartsWith('-')) { if ($t.Contains('c')) { $hasC = $true }; continue }
        if ($t.StartsWith('+')) { continue }
        # The first operand is the -c payload, or a script file.
        if ($hasC) { return (Inspect-Payload -Label "$sh -c" -Payload $t -Depth $Depth -Cwd $Cwd) }
        return (New-Verdict 'allow')
    }
    return (New-Verdict 'allow')
}

# Shell quote removal on one word; see unquote_word in lib/tokenize-shell.sh.
function Get-DequotedWord {
    param([string]$S)
    # A Windows path typed without quotes keeps its backslashes, so that
    # `rm -rf C:\Windows` is still seen as an absolute path.
    if ($S -match '^([A-Za-z]:[\\/]|\\\\|\.{1,2}\\)' -and $S.IndexOfAny([char[]]@("'", '"')) -lt 0) { return $S }
    $out = New-Object System.Text.StringBuilder
    $q = ''
    $len = $S.Length
    for ($i = 0; $i -lt $len; $i++) {
        $ch = [string]$S[$i]
        if ($q -eq "'") {
            if ($ch -eq "'") { $q = '' } else { [void]$out.Append($ch) }
        } elseif ($q -eq '"') {
            if ($ch -eq '"') {
                $q = ''
            } elseif ($ch -eq '\') {
                $i++
                if ($i -lt $len) {
                    if (-not ('$`"\' + "`n").Contains($S[$i])) { [void]$out.Append($ch) }
                    [void]$out.Append($S[$i])
                }
            } else {
                [void]$out.Append($ch)
            }
        } elseif ($ch -eq "'" -or $ch -eq '"') {
            $q = $ch
        } elseif ($ch -eq '\') {
            if ($i -lt $len - 1) {
                $i++
                [void]$out.Append($S[$i])
            } else {
                [void]$out.Append($ch)
            }
        } elseif ($ch -eq '$' -and $i + 1 -lt $len -and $S[$i + 1] -eq "'") {
            # An ANSI-C $'...' with an escape in it stays as written, so that it
            # reads as an expansion that cannot be resolved.
            $close = $S.IndexOf("'", $i + 2)
            $inner = if ($close -lt 0) { $S.Substring($i + 2) } else { $S.Substring($i + 2, $close - $i - 2) }
            if ($inner.Contains('\')) {
                [void]$out.Append($S.Substring($i))
                break
            }
            [void]$out.Append($inner)
            $i = $i + 2 + $inner.Length
        } else {
            [void]$out.Append($ch)
        }
    }
    return $out.ToString()
}

# Record NAME=value, or forget NAME when the value still holds an expansion
# (`$`, `$(`, a backtick), is an array (a value that starts with an opening
# parenthesis) or is an append (+=); see track_assign.
function Add-TrackedAssignment {
    param($Vars, [string]$Word)
    $eq = $Word.IndexOf('=')
    $name = $Word.Substring(0, $eq)
    $value = $Word.Substring($eq + 1)
    $known = $true
    if ($name.EndsWith('+')) { $name = $name.Substring(0, $name.Length - 1); $known = $false }
    if ($name -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*$') { return }
    if ($value -match '[$`]' -or $value.StartsWith('(')) { $known = $false }
    if ($known) { $Vars[$name] = $value } else { [void]$Vars.Remove($name) }
}

# The assignments of an assignment-only sub-command or of
# `export|declare|local|readonly|typeset NAME=value`, and what `unset NAME`
# removes (`unset -f NAME` removes a function); see track_vars.
function Update-TrackedVars {
    param($Vars, [string[]]$Tokens)
    $head = $Tokens[0]
    $words = Skip-First $Tokens
    $forget = $false
    if ($head -ceq 'unset') {
        if (@($words | Where-Object { $_ -cmatch '^-.*f' }).Count -gt 0) { return }
        foreach ($t in $words) {
            if (-not $t.StartsWith('-')) { [void]$Vars.Remove($t) }
        }
        return
    }
    if (@('declare','local','readonly','typeset') -ccontains $head) {
        # An array, a nameref or a case-converting variable does not hold its
        # literal value.
        $forget = @($words | Where-Object { $_ -cmatch '^-.*[aAnlu]' }).Count -gt 0
    } elseif ($head -cne 'export') {
        # An array value may be split over words (`X=(rm -rf)`), so forget it
        # even though the other words are no assignments.
        $words = $Tokens
        $only = $true
        foreach ($t in $words) {
            $eq = $t.IndexOf('=')
            if ($eq -lt 0) { $only = $false }
            elseif ($t.Substring($eq + 1).StartsWith('(')) { Add-TrackedAssignment -Vars $Vars -Word $t }
        }
        if (-not $only) { return }
    }
    foreach ($t in $words) {
        if ($t.StartsWith('-') -or $t.StartsWith('+')) { continue }
        $eq = $t.IndexOf('=')
        if ($forget) {
            [void]$Vars.Remove($(if ($eq -lt 0) { $t } else { $t.Substring(0, $eq) }))
        } elseif ($eq -ge 0) {
            Add-TrackedAssignment -Vars $Vars -Word $t
        }
    }
}

# Nothing says what the head runs, but it may be rm or a shell. Ask when the
# arguments would make rm refuse, or when the operand of a flag ending in c
# would make a shell refuse. See inspect_unresolved_head.
function Inspect-UnresolvedHead {
    param([string]$Head, [string[]]$Rest, [int]$Depth, [string]$Cwd)
    $r = Inspect-Rm -Tokens (@('rm') + @($Rest)) -Cwd $Cwd
    if ($r.D -ne 'allow') {
        return (New-Verdict 'ask' "The command name comes from $Head, which cannot be resolved statically; as rm this command would be refused ($($r.R)). Confirm to proceed.")
    }
    for ($k = 0; $k -lt $Rest.Count; $k++) {
        if ($Rest[$k] -cmatch '^-[A-Za-z]*c$') {
            $r = Inspect-InlineShell -Tokens (@($Head, '-c') + @($Rest | Select-Object -Skip ($k + 1))) -Depth $Depth -Cwd $Cwd
            if ($r.D -eq 'allow') { return $r }
            return (New-Verdict 'ask' "The command name comes from $Head, which cannot be resolved statically; if it is a shell, this payload would be refused ($($r.R)). Confirm to proceed.")
        }
    }
    return (New-Verdict 'allow')
}

# argv[0] is an expansion outside a payload. A tracked `$NAME` / `${NAME}`, or
# the literal default of `${NAME:-word}`, is replaced by its words and inspected.
# Otherwise `$SHELL` and `$BASH` name a shell by definition and get its decision,
# and any other head is unresolved.
function Inspect-VarHead {
    param([string[]]$Tokens, [string]$Cwd, $Vars)
    $head = $Tokens[0]
    $rest = Skip-First $Tokens
    $name = ''; $op = ''; $word = ''
    if ($head -cmatch '^\$\{([A-Za-z_][A-Za-z0-9_]*)(:?[-=])(.*)\}$') {
        $name = $Matches[1]; $op = $Matches[2]; $word = $Matches[3]
    } elseif ($head -cmatch '^\$\{([A-Za-z_][A-Za-z0-9_]*)\}$' -or $head -cmatch '^\$([A-Za-z_][A-Za-z0-9_]*)$') {
        $name = $Matches[1]
    }
    $value = ''
    $known = $false
    if ($name -and $null -ne $Vars -and $Vars.ContainsKey($name)) {
        $value = $Vars[$name]
        $known = $true
    }
    # `:-` and `:=` also take the word when the variable is empty. An empty
    # word says nothing about what runs when the variable is set.
    if ($op.StartsWith(':') -and -not $value) { $known = $false }
    if ($op -and -not $known -and $word -and $word -notmatch '[$`]') {
        $value = $word
        $known = $true
    }
    if ($known) {
        $words = @($value -split '\s+' | Where-Object { $_ -ne '' })
        return (Inspect-Argv -Tokens (@($words) + @($rest)) -Depth 0 -Cwd $Cwd -Vars $Vars)
    }
    if (@('$SHELL','${SHELL}','$BASH','${BASH}') -ccontains $head) {
        return (Inspect-InlineShell -Tokens $Tokens -Depth 0 -Cwd $Cwd)
    }
    return (Inspect-UnresolvedHead -Head $head -Rest $rest -Depth 0 -Cwd $Cwd)
}

function Inspect-Argv {
    param([string[]]$Tokens, [int]$Depth, [string]$Cwd, $Vars = $null)
    $Tokens = (Strip-Wrappers -Tokens @($Tokens | Where-Object { $null -ne $_ })).Tokens
    if ($Tokens.Count -eq 0) { return (New-Verdict 'allow') }

    $cmd0 = $Tokens[0]
    # A command run with a rebound IFS is trying to fool the parser through field
    # splitting. `while IFS= read -r line` only reads a line verbatim.
    if ($cmd0 -cmatch '^IFS\+?=') {
        if ($Tokens.Count -gt 1 -and @('read','readarray','mapfile') -ccontains $Tokens[1]) { return (New-Verdict 'allow') }
        return (New-Verdict 'deny' 'Suspicious IFS reassignment in command scope')
    }

    # An unquoted `$(...)/rm` arrives as `$()` and `/rm`: the path is the head.
    if ($cmd0 -ceq '$()' -and $Tokens.Count -gt 1 -and $Tokens[1].StartsWith('/')) {
        $Tokens = Skip-First $Tokens
        $cmd0 = $Tokens[0]
    }

    # A path after an expansion (`$X/bin/rm`, `"$(...)/rm"`) leaves a plain
    # basename, which is matched below. Anything else is no command name:
    # `${X:-/bin/rm}` would read as `rm}`.
    $name = $cmd0 -replace '^.*[\\/]', ''
    if ($cmd0.StartsWith('$(') -or $cmd0.StartsWith('`')) {
        # The substituted command was split out and inspected on its own, but
        # the outer arguments were not.
        if ($name -match '[$`]') {
            return (Inspect-UnresolvedHead -Head '$(...)' -Rest (Skip-First $Tokens) -Depth $Depth -Cwd $Cwd)
        }
    } elseif ($cmd0.StartsWith('$')) {
        # Inside a payload, a head that is a parameter expansion runs text this
        # guard cannot see.
        if ($Depth -gt 0) {
            return (New-Verdict 'deny' "Inline shell payload runs a variable expansion ($cmd0) that cannot be statically inspected; blocked (fail-closed)")
        }
        # Outside a payload, resolve a variable head (#971). A tracked value holds
        # no expansion, so another one can only come from a word of the command
        # itself, and this ends (`X=sudo; $X $SHELL -c ...`). The backslash of an
        # ANSI-C `$'r\x6d'` is not a Windows path separator.
        if ($name -match '[$}`]' -or $cmd0.StartsWith("`$'")) {
            return (Inspect-VarHead -Tokens $Tokens -Cwd $Cwd -Vars $Vars)
        }
    }

    # Match on the basename so `/bin/rm` and `/usr/bin/git` are inspected too.
    switch -CaseSensitive ($name) {
        'eval' {
            $rest = Skip-First $Tokens
            if ($rest.Count -eq 0) { return (New-Verdict 'allow') }
            return (Inspect-Payload -Label 'eval' -Payload ($rest -join ' ') -Depth $Depth -Cwd $Cwd)
        }
        { @('bash','sh','zsh','dash','ksh','fish') -ccontains $_ } { return (Inspect-InlineShell -Tokens $Tokens -Depth $Depth -Cwd $Cwd) }
        'rm' {
            $r = Inspect-Rm -Tokens $Tokens -Cwd $Cwd
            if ($r.D -eq 'allow' -and $script:EachInput) {
                return (New-Verdict 'ask' 'rm through xargs, parallel or find -exec removes every input permanently. Confirm to proceed, or list the inputs first.')
            }
            return $r
        }
        'chmod' { return (Inspect-Chmod -Tokens $Tokens) }
        'git'   { return (Inspect-Git -Tokens $Tokens -Cwd $Cwd) }
        'find'  { return (Inspect-Find -Tokens $Tokens -Depth $Depth -Cwd $Cwd -Vars $Vars) }
        'gh'    { return (Inspect-Gh -Tokens $Tokens) }
    }
    return (New-Verdict 'allow')
}

# Fetch piped (or substituted) into an interpreter: the splitter emits a
# substitution's inner command before its outer command, so
# `eval "$(curl ...)"` and `source <(curl ...)` arrive as curl, then eval.
function Test-IsFetch {
    param([string]$Sub, [string]$Head)
    $name = $Head -replace '^.*[\\/]', ''
    if ($name -ceq 'curl' -or $name -ceq 'wget') { return $true }
    return ($Sub -match '\bcurl\b' -or $Sub -match '\bwget\b')
}

# The verdict on the command after a fetch, with the wrappers already gone from
# $Head; $null when there is nothing to say.
function Get-FetchReceiverVerdict {
    param([string]$Head)
    $refused = 'Remote script execution via pipe blocked for security'
    if (@('$SHELL','${SHELL}','$BASH','${BASH}') -ccontains $Head) { return (New-Verdict 'deny' $refused) }
    $name = $Head -replace '^.*[\\/]', ''
    if (@('sh','bash','zsh','dash','ksh','python','python2','python3','perl','ruby','node','eval','source','.') -ccontains $name) {
        return (New-Verdict 'deny' $refused)
    }
    if ($Head.StartsWith('$') -or $Head.StartsWith('`')) {
        return (New-Verdict 'ask' "A download reaches a command name that cannot be resolved ($Head); if it is a shell, this is remote execution. Confirm to proceed.")
    }
    return $null
}

# --- Text a shell reads as commands on standard input (#1029) ----------------
# `echo 'rm -rf /' | bash` and `bash <<< 'rm -rf /'` run the same command as
# `bash -c 'rm -rf /'`. See the bash twin.

# 0 when a word as written holds no expansion outside single quotes, 1 for a
# parameter expansion or a $'...' / $"..." string, 2 for a command or process
# substitution. See raw_expansion.
function Get-RawExpansion {
    param([string]$S)
    $q = ''
    $kind = 0
    for ($i = 0; $i -lt $S.Length; $i++) {
        $ch = $S[$i]
        if ($q -eq "'") {
            if ($ch -eq "'") { $q = '' }
            continue
        }
        $next = if ($i + 1 -lt $S.Length) { [string]$S[$i + 1] } else { '' }
        if ($ch -eq '\') { $i++ }
        elseif ($ch -eq "'") { if ($q -ne '"') { $q = "'" } }
        elseif ($ch -eq '"') { $q = if ($q -eq '"') { '' } else { '"' } }
        elseif ($ch -eq '`') { return 2 }
        elseif ($ch -eq '<' -or $ch -eq '>') { if ($q -ne '"' -and $next -eq '(') { return 2 } }
        elseif ($ch -eq '$') {
            if ($next -eq '(') { return 2 }
            if ($next -cmatch '^[A-Za-z_0-9{@*#?$!-]$') { $kind = 1 }
            elseif (($next -eq "'" -or $next -eq '"') -and $q -ne '"') { $kind = 1 }
        }
    }
    return $kind
}

# The redirection a word as written is: Kind '' (none), 'here' (a
# here-string) or 'other'; TakesNext when the target is the next word. Where a
# redirection points does not matter to the standard input rule (#1033): with
# a pipe, zsh (MULTIOS) writes standard output to the pipe as well as to the
# file, and reads the pipe before the file or the here-string. See redir_word.
function Get-Redirection {
    param([string]$W)
    $r = [pscustomobject]@{ Kind = ''; TakesNext = $false }
    if ($W -cmatch '^[0-9]?[<>]\(') { return $r }
    if ($W -cmatch '^[0-9]?<<<$') { $r.Kind = 'here'; $r.TakesNext = $true; return $r }
    if ($W -cmatch '^[0-9]?<<<') { $r.Kind = 'here'; return $r }
    if ($W -cmatch '^([0-9]?(<|>|>>|<&|>&|>\||<>|<<|<<-)|&>|&>>)$') { $r.Kind = 'other'; $r.TakesNext = $true; return $r }
    if ($W -cmatch '^([0-9]?[<>]|&>)') { $r.Kind = 'other' }
    return $r
}

# The text with the backslash escapes of `echo -e` or of a printf format
# applied. `\"` and `\'` are escapes of printf only. $null when an escape asks
# for a character not computed here (\0, \x, \u, \c, \e, \a, ...). See
# shell_escapes.
function Get-ShellEscaped {
    param([string]$Mode, [string]$S)
    $out = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $S.Length; $i++) {
        $ch = $S[$i]
        if ($ch -ne '\' -or $i + 1 -ge $S.Length) { [void]$out.Append($ch); continue }
        $i++
        $c = $S[$i]
        if ($c -eq '\') { [void]$out.Append('\') }
        elseif ($c -ceq 'n') { [void]$out.Append("`n") }
        elseif ($c -ceq 't') { [void]$out.Append("`t") }
        elseif ($c -eq '"' -or $c -eq "'") {
            if ($Mode -ne 'printf') { [void]$out.Append('\') }
            [void]$out.Append($c)
        }
        elseif ('abcefrvEuUx01234567'.IndexOf($c) -ge 0) { return $null }
        else { [void]$out.Append('\').Append($c) }
    }
    return $out.ToString()
}

# What printf writes: only %s and %% are formatted, and the format is reused
# while arguments remain, as printf does. $null on any other conversion or on
# an escape Get-ShellEscaped does not compute. See printf_text.
function Get-PrintfText {
    param([string[]]$Words)
    $fmt = $Words[0]
    $rest = Skip-First $Words
    $out = [System.Text.StringBuilder]::new()
    $ai = 0
    while ($true) {
        $used = $false
        for ($i = 0; $i -lt $fmt.Length; $i++) {
            $ch = $fmt[$i]
            if ($ch -eq '\') {
                $e = Get-ShellEscaped -Mode 'printf' -S $fmt.Substring($i, [Math]::Min(2, $fmt.Length - $i))
                if ($null -eq $e) { return $null }
                [void]$out.Append($e)
                $i++
            } elseif ($ch -eq '%') {
                $i++
                $c = if ($i -lt $fmt.Length) { [string]$fmt[$i] } else { '' }
                if ($c -eq '%') { [void]$out.Append('%') }
                elseif ($c -ceq 's') {
                    $used = $true
                    if ($ai -lt $rest.Count) { [void]$out.Append($rest[$ai]) }
                    $ai++
                } else { return $null }
            } else {
                [void]$out.Append($ch)
            }
        }
        if (-not ($used -and $ai -lt $rest.Count)) { break }
    }
    return $out.ToString()
}

# The words of a sub-command as written (Raw) and after quote removal (Val),
# and in Head the index of its real command, the grammar and the wrappers in
# front of it gone (Val holds that command name without them). Head is -1 when
# there is none, or when a wrapper turned the words into a payload (`env -S`,
# watch). See real_words.
function Get-RealWords {
    param([string]$Sub)
    $raw = @(Tokenize-Argv -Sub $Sub -Raw)
    $val = [string[]]@($raw | ForEach-Object {
        if ($_.IndexOfAny([char[]]@("'", '"', '\')) -ge 0) { Get-DequotedWord $_ } else { $_ }
    })
    $result = [pscustomobject]@{ Raw = [string[]]$raw; Val = $val; Head = -1 }
    $end = $script:RwEnd
    $saved = $script:EachInput
    try {
        $tokens = (Strip-CompoundSyntax -Tokens (@($val) + $end)).Tokens
        $tokens = @((Strip-Wrappers -Tokens $tokens).Tokens)
    } finally {
        $script:EachInput = $saved
    }
    if ($tokens.Count -lt 2 -or $tokens[$tokens.Count - 1] -cne $end) { return $result }
    $result.Head = $val.Count + 1 - $tokens.Count
    $result.Val[$result.Head] = $tokens[0]
    return $result
}

# What an echo or printf sub-command writes to the pipe. Kind is 'none' when it
# is neither or writes nothing there, 'text' when Texts holds the text (two
# readings for an echo with a backslash: bash's echo leaves escapes alone,
# zsh's and dash's apply them), 'unknown' when it holds an expansion or an
# escape or format not computed here, and 'subst' when that expansion is a
# command substitution. See producer_text.
function Get-ProducerText {
    param([string]$Sub)
    $none = [pscustomobject]@{ Kind = 'none'; Texts = @() }
    $rw = Get-RealWords -Sub $Sub
    if ($rw.Head -lt 0) { return $none }
    $name = $rw.Val[$rw.Head] -replace '^.*[\\/]', ''
    if ($name -cne 'echo' -and $name -cne 'printf') { return $none }
    $words = [System.Collections.Generic.List[string]]::new()
    $exp = 0
    $n = $rw.Raw.Count
    # A redirection, also one in front of the command (`>f echo x`), is no
    # text, and it does not keep the text from the pipe (Get-Redirection).
    for ($i = 0; $i -lt $n; $i++) {
        if ($i -eq $rw.Head) { continue }
        $r = Get-Redirection -W $rw.Raw[$i]
        if ($r.Kind) {
            if ($r.TakesNext) { $i++ }
            continue
        }
        if ($i -lt $rw.Head) { continue }
        $e = Get-RawExpansion $rw.Raw[$i]
        if ($e -gt $exp) { $exp = $e }
        $words.Add($rw.Val[$i])
    }
    if ($name -ceq 'printf') {
        if ($words.Count -gt 0 -and $words[0].StartsWith('-v')) { return $none }
        if ($words.Count -gt 0 -and $words[0] -ceq '--') { $words.RemoveAt(0) }
        # printf with no format writes nothing.
        if ($words.Count -eq 0) { return $none }
    } else {
        while ($words.Count -gt 0 -and $words[0] -cmatch '^-[neE]+$') { $words.RemoveAt(0) }
    }
    if ($exp -eq 1) { return [pscustomobject]@{ Kind = 'unknown'; Texts = @() } }
    if ($exp -eq 2) { return [pscustomobject]@{ Kind = 'subst'; Texts = @() } }
    if ($name -ceq 'printf') {
        $t = Get-PrintfText -Words $words.ToArray()
        if ($null -eq $t) { return [pscustomobject]@{ Kind = 'unknown'; Texts = @() } }
        return [pscustomobject]@{ Kind = 'text'; Texts = @($t) }
    }
    $text = $words -join ' '
    if (-not $text.Contains('\')) { return [pscustomobject]@{ Kind = 'text'; Texts = @($text) } }
    $escaped = Get-ShellEscaped -Mode 'echo' -S $text
    if ($null -eq $escaped) { return [pscustomobject]@{ Kind = 'unknown'; Texts = @($text) } }
    return [pscustomobject]@{ Kind = 'text'; Texts = @($text, $escaped) }
}

# The verdict on a shell that reads its commands from standard input, when that
# input is a here-string or what an echo or printf writes; $null when there is
# nothing to say. A receiver that cannot be resolved asks when the text would be
# refused or asks. See inspect_stdin_shell.
function Inspect-StdinShell {
    param([string]$Sub, [string]$ProducerSub, [bool]$Fetched, [int]$Depth, [string]$Cwd)
    $rw = Get-RealWords -Sub $Sub
    if ($rw.Head -lt 0) { return $null }
    $head = $rw.Val[$rw.Head]
    $name = $head -replace '^.*[\\/]', ''
    if (@('$SHELL', '${SHELL}', '$BASH', '${BASH}') -ccontains $head) { $kind = 'shell' }
    elseif ($head.StartsWith('$') -or $head.StartsWith('`')) { $kind = 'unresolved' }
    elseif (@('bash', 'sh', 'zsh', 'dash', 'ksh', 'fish') -ccontains $name) { $kind = 'shell' }
    else { return $null }

    $hasS = $false
    $opts = $true
    $unknown = $false
    $texts = [System.Collections.Generic.List[string]]::new()
    $n = $rw.Raw.Count
    # A redirection may also stand in front of the command (`<<< x bash`).
    # Every here-string and the pipe are read, as zsh reads them one after the
    # other (Get-Redirection).
    for ($i = 0; $i -lt $n; $i++) {
        if ($i -eq $rw.Head) { continue }
        $w = $rw.Raw[$i]
        $r = Get-Redirection -W $w
        if ($r.Kind -eq 'here') {
            if ($r.TakesNext) {
                if ($i + 1 -lt $n) { $hereRaw = $rw.Raw[$i + 1]; $hereVal = $rw.Val[$i + 1] } else { $hereRaw = ''; $hereVal = '' }
                $i++
            } else {
                $hereRaw = $w.Substring($w.IndexOf('<<<') + 3)
                $hereVal = Get-DequotedWord $hereRaw
            }
            if ((Get-RawExpansion $hereRaw) -eq 0) { $texts.Add($hereVal) } else { $unknown = $true }
            continue
        }
        if ($r.Kind) {
            if ($r.TakesNext) { $i++ }
            continue
        }
        if ($i -lt $rw.Head) { continue }
        $v = $rw.Val[$i]
        if ($opts) {
            if (@('-o', '+o', '-O', '+O', '--rcfile', '--init-file') -ccontains $v) { $i++; continue }
            if ($v -ceq '--') { $opts = $false; continue }
            if ($v.StartsWith('--') -or $v.StartsWith('+')) { continue }
            if ($v.StartsWith('-')) {
                # A -c payload is inspected as an inline shell.
                if ($v.Contains('c')) { return $null }
                if ($v.Contains('s')) { $hasS = $true }
                continue
            }
        }
        # An operand is a script file, unless -s makes it an argument.
        if (-not $hasS) { return $null }
        $opts = $false
    }

    $label = "$name stdin"
    if ($ProducerSub) {
        $p = Get-ProducerText -Sub $ProducerSub
        # An echo whose escapes are not computed still has its literal reading.
        foreach ($t in $p.Texts) { $texts.Add($t) }
        # `echo "$(curl ...)" | bash` is `curl ... | bash`.
        if ($p.Kind -eq 'subst' -and $Fetched) { return (Get-FetchReceiverVerdict -Head $head) }
        if ($p.Kind -eq 'unknown' -or $p.Kind -eq 'subst') { $unknown = $true }
    }
    if ($texts.Count -eq 0 -and -not $unknown) { return $null }

    $reason = ''
    # The remedy of a payload's ask goes with its reason (#1094).
    $remedy = $null
    if ($unknown) {
        $reason ="The text that $head reads as commands on standard input holds an expansion, an escape or a printf format that cannot be inspected statically. Confirm to proceed."
    }
    foreach ($t in $texts) {
        $r = Inspect-Payload -Label $label -Payload $t -Depth $Depth -Cwd $Cwd
        if ($r.D -eq 'ask') {
            if (-not $reason) { $reason = $r.R; $remedy = $r.M }
        } elseif ($r.D -eq 'deny') {
            if ($kind -eq 'shell') { return $r }
            $reason = $r.R
            $remedy = $null
            break
        }
    }
    if (-not $reason) { return $null }
    if ($kind -eq 'unresolved') {
        return (New-Verdict 'ask' "The command name comes from $head, which cannot be resolved statically; if it is a shell, the text on its standard input would be refused ($reason). Confirm to proceed.")
    }
    return (New-Verdict 'ask' $reason $remedy)
}

# Where a `cd`/`pushd` sub-command moves the directory later checks use.
function Get-CdTarget {
    param([string[]]$Tokens, [string]$Cwd)
    foreach ($t in (Skip-First $Tokens)) {
        if (@('-P','-L','-e','-@','--') -ccontains $t) { continue }
        return (Resolve-Dir -Base $Cwd -P $t)
    }
    return $HOME
}

# Inspect every sub-command. A deny returns at once; asks are collected and
# reported only when nothing denies.
function Inspect-Command {
    param([string]$Cmd, [int]$Depth, [string]$Cwd)
    # A backslash-newline is no separator: `rm \<newline>-rf ~` is one command.
    $Cmd = $Cmd.Replace("\`r`n", '').Replace("\`n", '')
    $asks = New-Object System.Collections.Generic.List[string]
    # The remedies of the asks (#1094); see Add-AskVerdict.
    $remedies = New-Object System.Collections.Generic.List[string]
    $askState = @{ Unremedied = $false }
    # Shell variable names are case-sensitive.
    $vars = [System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal)
    $cwdStack = New-Object System.Collections.Generic.Stack[string]
    $prevFetch = $false
    $prev2Fetch = $false
    $prevSub = ''
    $prevHead = ''
    $prev2Sub = ''
    $prev2Head = ''
    # A payload of `xargs sh -c '...'` runs once per input as well.
    $eachInput = $script:EachInput
    try {
        foreach ($sub in @(Flatten-Subcommands -Cmd $Cmd)) {
            if ([string]::IsNullOrWhiteSpace($sub)) { continue }
            if ($sub -match '\$\{IFS\}' -or $sub -match '\$IFS\b') {
                return (New-Verdict 'deny' 'Suspicious IFS-based whitespace obfuscation in command')
            }

            # Tokenize, without the shell grammar.
            $compound = Strip-CompoundSyntax -Tokens @(Tokenize-Argv -Sub $sub)
            $tokens = $compound.Tokens

            # The command behind any wrappers receives a fetch.
            $script:EachInput = $eachInput
            $stripped = (Strip-Wrappers -Tokens $tokens).Tokens
            $head = if ($stripped.Count -gt 0) { $stripped[0] } else { '' }

            # Fetch piped to an interpreter. The inner command of a substitution
            # stands between a fetch and a `$(...)` receiver.
            $v = $null
            if ($prevFetch) {
                $v = Get-FetchReceiverVerdict -Head $head
            } elseif ($prev2Fetch -and ($head.StartsWith('$(') -or $head.StartsWith('`'))) {
                $v = Get-FetchReceiverVerdict -Head $head
            }
            if ($v) {
                if ($v.D -eq 'deny') { return $v }
                Add-AskVerdict $asks $remedies $askState $v
            }

            # A shell that reads its commands from standard input: a here-string,
            # or what the echo or printf before it writes (#1029). The inner
            # command of a substitution stands between the producer and a
            # `$(...)` receiver. The cheap tests come first.
            $psub = ''
            $fetched = $prev2Fetch
            if ($head.StartsWith('$(') -or $head.StartsWith('`')) {
                if (@('echo', 'printf') -ccontains ($prev2Head -replace '^.*[\\/]', '')) { $psub = $prev2Sub; $fetched = $false }
            } elseif (@('echo', 'printf') -ccontains ($prevHead -replace '^.*[\\/]', '')) {
                $psub = $prevSub
            }
            $stdinCheck = [bool]$psub -or $sub.Contains('<<<')
            if ($stdinCheck -and -not ($head.StartsWith('$') -or $head.StartsWith('`'))) {
                $stdinCheck = @('bash', 'sh', 'zsh', 'dash', 'ksh', 'fish') -ccontains ($head -replace '^.*[\\/]', '')
            }
            if ($stdinCheck) {
                $v = Inspect-StdinShell -Sub $sub -ProducerSub $psub -Fetched $fetched -Depth $Depth -Cwd $Cwd
                if ($v) {
                    if ($v.D -eq 'deny') { return $v }
                    Add-AskVerdict $asks $remedies $askState $v
                }
            }

            $prev2Fetch = $prevFetch
            $prevFetch = Test-IsFetch -Sub $sub -Head $head
            $prev2Sub = $prevSub
            $prev2Head = $prevHead
            $prevSub = $sub
            $prevHead = $head

            for ($k = 0; $k -lt $compound.Opens; $k++) { $cwdStack.Push($Cwd) }

            if ($tokens.Count -gt 0 -and ($tokens[0] -ceq 'cd' -or $tokens[0] -ceq 'pushd')) {
                $Cwd = Get-CdTarget -Tokens $tokens -Cwd $Cwd
            }
            if ($tokens.Count -gt 0 -and ($tokens[0].Contains('=') -or @('export','declare','local','readonly','typeset','unset') -ccontains $tokens[0])) {
                Update-TrackedVars -Vars $vars -Tokens $tokens
            }
            $r = Inspect-Argv -Tokens $tokens -Depth $Depth -Cwd $Cwd -Vars $vars
            if ($r.D -eq 'deny') { return $r }
            if ($r.D -eq 'ask') { Add-AskVerdict $asks $remedies $askState $r }

            # A subshell's `cd` ends with it.
            for ($k = 0; $k -lt $compound.Closes -and $cwdStack.Count -gt 0; $k++) { $Cwd = $cwdStack.Pop() }
        }
    }
    finally {
        $script:EachInput = $eachInput
    }
    if ($asks.Count -gt 0) {
        $m = if ($askState.Unremedied) { '' } else { $remedies -join ' ' }
        return (New-Verdict 'ask' ($asks -join '; ') $m)
    }
    return (New-Verdict 'allow')
}

# Invoke-DangerousCommandGuard -CMD <command> -hookCwd <cwd>
# The verdict on <command> run in <cwd>. Ends in one of the four verdict
# functions; does not return. The verdict functions read $CMD.
function Invoke-DangerousCommandGuard {
    param([string]$CMD, [string]$hookCwd)

    # Performance guard: bail to coarse regex for very large inputs (matches the
    # bash variant's 16 KiB threshold).
    $maxBytes = if ($env:DCG_TOKENIZER_MAX_BYTES) { [int]$env:DCG_TOKENIZER_MAX_BYTES } else { 16384 }
    if ($CMD.Length -gt $maxBytes) {
        $rxOptions = [System.Text.RegularExpressions.RegexOptions]
        $script:CoarseOptions = $rxOptions::Multiline
        if ([enum]::GetNames($rxOptions) -contains 'NonBacktracking') {
            $script:CoarseOptions = $script:CoarseOptions -bor $rxOptions::NonBacktracking
        }
        $script:CoarseBudget = [TimeSpan]::FromSeconds(1)
        try {
            # A failed preparation leaves the raw text to scan. The legacy regexes
            # keep the case-insensitivity they had as -match.
            try { $coarseText = Get-CoarseText -Text $CMD } catch { $coarseText = $CMD }
            # A recursive rm is left to Invoke-CoarseScan, which knows the deny
            # tier (#1027).
            if (Test-CoarseMatch $coarseText '(?i)chmod\s+(0?777|a\+rwx|[246][0-9][0-9][0-9])') {
                Respond-Deny 'Dangerous permission change (777/a+rwx) blocked for security'
            }
            # A wrapper may stand in front of the receiver (#991), and a subshell or
            # a group around it (#1034).
            if (Test-CoarseMatch $coarseText '(?i)(curl|wget)\s.*\|\s*([({]\s*)*((sudo|doas|env|exec|nohup|command|time)\s+(-\S+\s+|[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*)?("?\$\{?(SHELL|BASH)\}?"?|(\S*/)?(sh|bash|zsh|dash|python[23]?|perl|ruby|node))(\s|[;&|)]|$)') {
                Respond-Deny 'Remote script execution via pipe blocked for security'
            }
            Invoke-CoarseScan -Text $coarseText -Budget $maxBytes
        } catch {
            $reason = "Input of $($CMD.Length) bytes exceeds the tokenizer budget ($maxBytes bytes) and the coarse scan did not finish ($($_.Exception.Message)), so it was not inspected. Confirm to proceed."
            Respond-Ask $reason (Get-DcgRemedy $reason)
        }
        Respond-AllowWithContext "Coarse-scan allow (input exceeds tokenizer budget of $maxBytes bytes)"
    }

    try {
        $verdict = Inspect-Command -Cmd $CMD -Depth 0 -Cwd $hookCwd
    } catch {
        Respond-Deny "dangerous-command-guard: inspection failed (fail-closed): $($_.Exception.Message)"
    }
    switch ($verdict.D) {
        'deny' { Respond-Deny $verdict.R }
        'ask'  {
            $m = if ($null -ne $verdict.M) { [string]$verdict.M } else { Get-DcgRemedy $verdict.R }
            Respond-Ask $verdict.R $m
        }
    }
    Respond-Allow
}

# CLI: run directly, not dot-sourced. A block or an ask always carries a reason
# on stderr: on Codex an exit code 2 with empty stderr does not block
# (docs/design/tool-neutral-layout.md, Run Results). An end without a verdict
# (a missing argument, an error) becomes a block with a reason.
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    function Send-CoreVerdict {
        param([int]$Code, [string]$Text, [string]$Remedy = '')
        if ($Code -eq 0) {
            if ($Text) { [Console]::Out.WriteLine($Text) }
        } else {
            if (-not $Text) {
                $Text = if ($Code -eq 3) { 'dangerous-command-guard: asks without a reason' } else { 'dangerous-command-guard: blocked without a reason (fail-closed)' }
            }
            [Console]::Error.WriteLine($Text)
            # The remedy of an ask, if it has one (#1094).
            if ($Code -eq 3 -and $Remedy) { [Console]::Out.WriteLine($Remedy) }
        }
        exit $Code
    }
    function Respond-Deny { param([string]$Reason) Send-CoreVerdict 2 $Reason }
    function Respond-Ask { param([string]$Reason, [string]$Remedy = '') Send-CoreVerdict 3 $Reason $Remedy }
    function Respond-Allow { Send-CoreVerdict 0 '' }
    function Respond-AllowWithContext { param([string]$Reason) Send-CoreVerdict 0 $Reason }

    if ($args.Count -lt 1) {
        Respond-Deny 'usage: dangerous-command-guard.ps1 <command> [<cwd>]; no command given, blocking (fail-closed)'
    }
    $cliCwd = if ($args.Count -ge 2 -and $args[1]) { [string]$args[1] } else { (Get-Location).Path }
    try {
        Invoke-DangerousCommandGuard -CMD ([string]$args[0]) -hookCwd $cliCwd
    } catch {
        Respond-Deny "dangerous-command-guard: the guard failed ($($_.Exception.Message)), blocking (fail-closed)"
    }
    Respond-Deny 'dangerous-command-guard: the guard ended without a verdict, blocking (fail-closed)'
}
