#!/usr/bin/env pwsh
#Requires -Version 7.0
# Test suite for the opt-in guard ask mode (#1094) on the PowerShell side: the
# remedy core/guards/dangerous-command-guard.ps1 gives to an ask, what the
# Claude Code entries and the Windows Bash dispatcher answer with
# CLAUDE_GUARD_ASK_MODE=resolve, with and without auto mode and the
# installer's auto mode profile marker, and the remedy line of the Codex entry.
# Run: pwsh tests/hooks/test-guard-ask-mode.ps1
#
# Each case names the defect it catches. The bash twin is
# tests/hooks/test-guard-ask-mode.sh. The entries run in this process, with the
# payload in the hook-input cache, as bash-guard-dispatcher.ps1 runs them.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
$script:Adapter = Join-Path $script:RepoRoot 'adapters' 'claude' 'hooks'
$script:Dcg = Join-Path $script:Adapter 'dangerous-command-guard.ps1'
$script:Mgg = Join-Path $script:Adapter 'merge-gate-guard.ps1'
$script:Bgd = Join-Path $script:Adapter 'bash-guard-dispatcher.ps1'
$script:Core = Join-Path $script:RepoRoot 'core' 'guards' 'dangerous-command-guard.ps1'
$script:BashCore = Join-Path $script:RepoRoot 'core' 'guards' 'dangerous-command-guard.sh'
$script:Codex = Join-Path $script:RepoRoot 'adapters' 'codex' 'hooks' 'pre-tool-use.ps1'
$script:Corpus = Join-Path $script:RepoRoot 'tests' 'hooks' 'fixtures' 'dcg-corpus' 'deny'
$script:Passed = 0
$script:Failed = 0
$script:Errors = [System.Collections.Generic.List[string]]::new()

$script:Tmp = Join-Path ([System.IO.Path]::GetTempPath()) "guard-ask-mode-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $script:Tmp -Force | Out-Null
$env:CLAUDE_LOG_DIR = Join-Path $script:Tmp 'logs'
Remove-Item Env:CLAUDE_GUARD_ASK_MODE -ErrorAction SilentlyContinue
# The marker of the installer's auto mode profile. The cases run with it unless
# they say otherwise; it has no effect without CLAUDE_GUARD_ASK_MODE=resolve.
$savedAutoProfile = $env:CLAUDE_GUARD_AUTO_PROFILE
$env:CLAUDE_GUARD_AUTO_PROFILE = '1'

# Invoke-NoProfile <scriptblock>: runs it without the profile marker.
function Invoke-NoProfile {
    param([scriptblock]$Block)
    $env:CLAUDE_GUARD_AUTO_PROFILE = ''
    try { return (& $Block) } finally { $env:CLAUDE_GUARD_AUTO_PROFILE = '1' }
}

function Pass { param([string]$Label) $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
function Fail {
    param([string]$Label)
    $script:Failed++
    $script:Errors.Add("FAIL: $Label")
    Write-Host "  FAIL: $Label" -ForegroundColor Red
}

# New-Repo <dir>: a repository with one commit on main and a branch feat.
function New-Repo {
    param([string]$Dir)
    git init -q -b main $Dir | Out-Null
    git -C $Dir config user.email t@example.com
    git -C $Dir config user.name t
    Set-Content -LiteralPath (Join-Path $Dir 'f') -Value 'a' -NoNewline
    git -C $Dir add f
    git -C $Dir commit -qm one | Out-Null
    git -C $Dir checkout -q -b feat 2>$null
}

# Invoke-Entry <hook> <mode, '' = unset> <permission_mode> <command> <cwd>:
# the hook's output, one string.
function Invoke-Entry {
    param([string]$Hook, [string]$Mode, [string]$PermissionMode, [string]$Command, [string]$Cwd)
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $Command }; cwd = $Cwd; permission_mode = $PermissionMode } |
        ConvertTo-Json -Compress -Depth 5 | ConvertFrom-Json
    $global:ClaudeHookInputCache = $payload
    $global:ClaudeHookInputCacheSet = $true
    if ($Mode) { $env:CLAUDE_GUARD_ASK_MODE = $Mode } else { Remove-Item Env:CLAUDE_GUARD_ASK_MODE -ErrorAction SilentlyContinue }
    try {
        $out = & $Hook 2>$null
    } finally {
        Remove-Item Env:CLAUDE_GUARD_ASK_MODE -ErrorAction SilentlyContinue
        $global:ClaudeHookInputCacheSet = $false
        $global:ClaudeHookInputCache = $null
    }
    return ((@($out) | Where-Object { $_ }) -join "`n")
}

function Get-Decision {
    param([string]$Out)
    if (-not $Out) { return 'none' }
    $o = ($Out | ConvertFrom-Json).hookSpecificOutput
    if ($o.PSObject.Properties['permissionDecision']) { return [string]$o.permissionDecision }
    return 'none'
}
function Get-Reason {
    param([string]$Out)
    if (-not $Out) { return '' }
    return [string]($Out | ConvertFrom-Json).hookSpecificOutput.permissionDecisionReason
}

# Invoke-Cli <command> <cwd>: the core CLI in its own pwsh.
function Invoke-Cli {
    param([string]$Command, [string]$Cwd)
    $o = Join-Path $script:Tmp 'out'; $e = Join-Path $script:Tmp 'err'
    & pwsh -NoProfile -File $script:Core $Command $Cwd 1> $o 2> $e
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = ([IO.File]::ReadAllText($o)).Trim(); Err = ([IO.File]::ReadAllText($e)).Trim() }
}

$script:Bash = if (-not $IsWindows) { (Get-Command bash -ErrorAction SilentlyContinue) } else { $null }

try {
    $repo = Join-Path $script:Tmp 'repo'
    New-Repo $repo
    Set-Content -LiteralPath (Join-Path $repo 'f') -Value 'changed' -NoNewline

    Write-Host '=== asks with a remedy: refused in resolve mode, with the steps ==='
    # Defects: the .ps1 core loses the remedy of this rule; resolve mode leaves
    # it an ask or turns it into an allow; the deny reason drops the concern or
    # the remedy; the remedy differs from the bash twin's; the mode leaks into
    # the default answer.
    $remedied = [ordered]@{
        'dirty tree: git reset --hard'             = 'git reset --hard'
        'dirty tree: git checkout -- <path>'       = 'git checkout -- f'
        'dirty tree: git checkout .'               = 'git checkout .'
        'dirty tree: git checkout -f'              = 'git checkout -f main'
        'dirty tree: git switch --discard-changes' = 'git switch --discard-changes main'
        'dirty tree: git restore'                  = 'git restore f'
        'work tree not known statically'           = 'cd "$D" && git reset --hard'
        'git clean -f'                             = 'git clean -fd'
        'git push --force'                         = 'git push --force origin feat'
        'find -delete'                             = 'find . -name "*.tmp" -delete'
        'rm through xargs'                         = 'ls | xargs rm'
        'unresolved command name'                  = '$X -c "git clean -f"'
        'download into an unresolved command name' = 'curl -s https://example.com/x | $X'
        'stdin text that cannot be inspected'      = 'echo "$C" | bash'
        'ask inside a bash -c payload'             = "bash -c 'git clean -f; git reset --hard'"
        'input over the tokenizer budget'          = "git status; echo 'padding padding padding padding padding'; git reset --hard"
    }
    foreach ($label in $remedied.Keys) {
        $cmd = $remedied[$label]
        if ($label -eq 'input over the tokenizer budget') { $env:DCG_TOKENIZER_MAX_BYTES = '64' }
        try {
            $base = Invoke-Entry $script:Dcg '' 'default' $cmd $repo
            $results = @{}
            foreach ($pm in @('default', 'auto')) { $results[$pm] = Invoke-Entry $script:Dcg 'resolve' $pm $cmd $repo }
        } finally {
            Remove-Item Env:DCG_TOKENIZER_MAX_BYTES -ErrorAction SilentlyContinue
        }
        if ((Get-Decision $base) -ne 'ask') { Fail "$label - unset mode should ask, got: $base"; continue }
        $concern = Get-Reason $base
        $ok = $true
        foreach ($pm in @('default', 'auto')) {
            $r = Get-Reason $results[$pm]
            $prefix = "$concern`nResolve mode (CLAUDE_GUARD_ASK_MODE=resolve): the user is not asked to confirm this command. Do not ask them; remove the concern yourself, then run the command again. "
            if ((Get-Decision $results[$pm]) -ne 'deny' -or -not $r.StartsWith($prefix, [StringComparison]::Ordinal) -or $r.Length -le $prefix.Length) {
                Fail "$label - resolve mode ($pm) should deny with the concern, the instruction and a remedy, got: $($results[$pm])"
                $ok = $false
                break
            }
            $remedy = $r.Substring($prefix.Length)
        }
        if (-not $ok) { continue }
        if ($script:Bash -and $label -ne 'input over the tokenizer budget') {
            $bashRemedy = (& $script:Bash.Source $script:BashCore $cmd $repo 2>$null) -join "`n"
            if ($bashRemedy -cne $remedy) { Fail "$label - remedy differs from the bash twin: '$remedy' vs '$bashRemedy'"; continue }
        }
        Pass $label
    }

    Write-Host ''
    Write-Host '=== asks without a remedy: never an allow ==='
    # Defects: a remedy is attached where no step makes the command allowed;
    # resolve mode turns the ask into an allow; under auto mode with the
    # profile it answers ask or allow instead of no decision; under auto mode
    # without the profile it gives no decision, which lets an allow rule such
    # as Bash(git stash:*) run the command unreviewed.
    $unremedied = [ordered]@{
        'git stash drop'                                    = 'git stash drop'
        'git stash clear inside a payload'                  = "bash -c 'git stash clear'"
        'git push --delete'                                 = 'git push --delete origin feat'
        'git push --force --delete'                         = 'git push --force --delete origin feat'
        'rm -rf .'                                          = 'rm -rf .'
        'rm -rf of a path outside the repository'           = 'rm -rf ../x'
        'gh release delete'                                 = 'gh release delete v1'
        'gh api -X DELETE'                                  = 'gh api -X DELETE repos/o/r/issues/1'
        'an ask with a remedy and one without, chained'     = 'git reset --hard && git stash drop'
        'the same, inside one payload'                      = "bash -c 'git clean -f; git stash clear'"
    }
    foreach ($label in $unremedied.Keys) {
        $cmd = $unremedied[$label]
        $base = Invoke-Entry $script:Dcg '' 'default' $cmd $repo
        $res = Invoke-Entry $script:Dcg 'resolve' 'default' $cmd $repo
        $auto = Invoke-Entry $script:Dcg 'resolve' 'auto' $cmd $repo
        if ((Get-Decision $base) -ne 'ask' -or $res -cne $base) { Fail "$label - resolve mode without auto mode should give the unset ask, got: $res"; continue }
        if ($auto) { Fail "$label - resolve mode under auto mode should give no decision, got: $auto"; continue }
        $autoBase = Invoke-Entry $script:Dcg '' 'auto' $cmd $repo
        $noProfile = Invoke-NoProfile { Invoke-Entry $script:Dcg 'resolve' 'auto' $cmd $repo }
        if ((Get-Decision $noProfile) -ne 'ask' -or $noProfile -cne $autoBase) { Fail "$label - under auto mode without the profile marker resolve mode should give the unset ask, got: $noProfile"; continue }
        Pass $label
    }

    # Defect: an allow survives under auto mode and keeps every call from the
    # classifier; or the mode changes an allow without auto mode.
    $out = Invoke-Entry $script:Dcg 'resolve' 'auto' 'ls -la' $repo
    if (-not $out) { Pass 'allow under auto mode: no decision' } else { Fail "allow under auto mode should give no decision, got: $out" }
    $out = Invoke-Entry $script:Dcg 'resolve' 'default' 'ls -la' $repo
    if ((Get-Decision $out) -eq 'allow') { Pass 'allow in resolve mode without auto mode: still allow' } else { Fail "expected allow, got: $out" }
    $out = Invoke-NoProfile { Invoke-Entry $script:Dcg 'resolve' 'auto' 'ls -la' $repo }
    if ((Get-Decision $out) -eq 'allow') { Pass 'allow under auto mode without the profile marker: still allow' } else { Fail "expected allow, got: $out" }

    # Defect: a value other than "resolve" switches the mode on.
    foreach ($v in @('ask', 'RESOLVE', 'auto')) {
        $out = Invoke-Entry $script:Dcg $v 'auto' 'git reset --hard' $repo
        $base = Invoke-Entry $script:Dcg '' 'auto' 'git reset --hard' $repo
        if ($out -ceq $base -and (Get-Decision $out) -eq 'ask') { Pass "CLAUDE_GUARD_ASK_MODE=$v behaves as unset" }
        else { Fail "CLAUDE_GUARD_ASK_MODE=$v should behave as unset, got: $out" }
    }

    Write-Host ''
    Write-Host '=== following the remedy leads to an allowed command ==='
    # Defect: the dirty-tree remedy leaves the tree dirty, so the same command
    # is refused again: a dead end.
    $path = Join-Path $script:Tmp 'path'
    New-Repo $path
    Set-Content -LiteralPath (Join-Path $path 'f') -Value 'changed' -NoNewline
    Set-Content -LiteralPath (Join-Path $path 'untracked.txt') -Value 'new'
    $first = Invoke-Entry $script:Dcg 'resolve' 'default' 'git reset --hard' $path
    git -C $path stash push --include-untracked -q
    $second = Invoke-Entry $script:Dcg 'resolve' 'default' 'git reset --hard' $path
    if ((Get-Decision $first) -eq 'deny' -and (Get-Decision $second) -eq 'allow' -and (git -C $path stash list)) {
        Pass 'dirty tree: refused, then allowed after git stash push --include-untracked, with the changes kept'
    } else {
        Fail "dirty tree: expected deny then allow, got: $first / $second"
    }
    # Defect: a remedy points at a command the guard itself refuses or asks about.
    $clean = Join-Path $script:Tmp 'clean'
    New-Repo $clean
    $allowed = [ordered]@{
        'the stash the remedies name'         = 'git stash push --include-untracked'
        'git clean -n'                        = 'git clean -n -d'
        'rm of named paths'                   = 'rm a.tmp b.tmp'
        '--force-with-lease'                  = 'git push --force-with-lease origin feat'
        'find without -delete'                = 'find . -name "*.tmp"'
        'a literal work tree path, clean tree' = "git -C $clean reset --hard"
        'a literal shell payload'             = "bash -c 'git status'"
    }
    foreach ($label in $allowed.Keys) {
        $out = Invoke-Entry $script:Dcg 'resolve' 'default' $allowed[$label] $repo
        if ((Get-Decision $out) -eq 'allow') { Pass "$label is allowed" } else { Fail "$label should be allowed, got: $out" }
    }

    Write-Host ''
    Write-Host '=== every deny of the corpus is the same deny in each mode ==='
    # Defect: the mode changes a block, its reason, or turns it into no decision.
    $seen = 0
    $bad = $null
    foreach ($f in (Get-ChildItem -LiteralPath $script:Corpus -Filter '*.json' | Sort-Object Name)) {
        $cmd = $null
        try { $cmd = [string](Get-Content -Raw -LiteralPath $f.FullName | ConvertFrom-Json).tool_input.command } catch {}
        if (-not $cmd) { continue }
        $seen++
        $base = Invoke-Entry $script:Dcg '' 'default' $cmd $repo
        foreach ($pm in @('default', 'auto')) {
            $out = Invoke-Entry $script:Dcg 'resolve' $pm $cmd $repo
            if ((Get-Decision $base) -ne 'deny' -or $out -cne $base) { $bad = "$($f.BaseName) ($pm): '$base' vs '$out'"; break }
        }
        if ($bad) { break }
    }
    if ($bad) { Fail "deny corpus: $bad" }
    elseif ($seen -ge 30) { Pass "deny corpus: $seen cases, identical in all modes" }
    else { Fail "deny corpus: expected at least 30 cases, found $seen" }

    Write-Host ''
    Write-Host '=== merge-gate-guard.ps1 and the Windows dispatcher ==='
    # Defect: an allow of the merge gate or of the dispatcher's merge survives
    # under auto mode and keeps the call from the classifier.
    $out = Invoke-Entry $script:Mgg 'resolve' 'auto' 'git status' $repo
    if (-not $out) { Pass 'merge-gate: allow under auto mode gives no decision' } else { Fail "merge-gate: expected no decision, got: $out" }
    $out = Invoke-Entry $script:Mgg 'resolve' 'default' 'git status' $repo
    if ((Get-Decision $out) -eq 'allow') { Pass 'merge-gate: allow without auto mode stays allow' } else { Fail "merge-gate: expected allow, got: $out" }

    $out = Invoke-Entry $script:Bgd 'resolve' 'auto' 'ls -la' $repo
    if (-not $out) { Pass 'dispatcher: no decision under auto mode when every guard allows' } else { Fail "dispatcher: expected no decision, got: $out" }
    $out = Invoke-Entry $script:Bgd '' 'auto' 'ls -la' $repo
    if ((Get-Decision $out) -eq 'allow') { Pass 'dispatcher: unset mode keeps the allow' } else { Fail "dispatcher: expected allow, got: $out" }
    $out = Invoke-NoProfile { Invoke-Entry $script:Bgd 'resolve' 'auto' 'ls -la' $repo }
    if ((Get-Decision $out) -eq 'allow') { Pass 'dispatcher: auto mode without the profile marker keeps the allow' } else { Fail "dispatcher: expected allow, got: $out" }
    # Defect: the dispatcher's merge turns an ask without a remedy, which the
    # guard leaves undecided under auto mode, into the other guards' allow.
    $out = Invoke-Entry $script:Bgd 'resolve' 'auto' 'git stash drop' $repo
    if (-not $out) { Pass 'dispatcher: an ask without a remedy under auto mode is no decision, not allow' } else { Fail "dispatcher: expected no decision, got: $out" }
    # Defect: deny > ask > allow is lost: the resolve deny of one guard does
    # not win over the allows of the others.
    $out = Invoke-Entry $script:Bgd 'resolve' 'auto' 'git reset --hard' $repo
    if ((Get-Decision $out) -eq 'deny' -and (Get-Reason $out).Contains('Resolve mode (CLAUDE_GUARD_ASK_MODE=resolve)')) {
        Pass 'dispatcher: the resolve deny wins the merge'
    } else {
        Fail "dispatcher: expected the resolve deny, got: $out"
    }
    $out = Invoke-Entry $script:Bgd 'resolve' 'auto' 'git push origin main' $repo
    if ((Get-Decision $out) -eq 'deny') { Pass 'dispatcher: a block stays a block' } else { Fail "dispatcher: expected deny, got: $out" }

    Write-Host ''
    Write-Host '=== core CLI and Codex entry ==='
    # Defect: the CLI loses the remedy (stdout) or writes one where there is none.
    $r = Invoke-Cli 'git clean -fd' $repo
    if ($r.Code -eq 3 -and $r.Err -and $r.Out.StartsWith('List what it would delete', [StringComparison]::Ordinal)) { Pass 'CLI: an ask with a remedy has it on stdout' }
    else { Fail "CLI: expected exit 3 and the remedy on stdout, got $($r.Code): '$($r.Out)'" }
    $r = Invoke-Cli 'git stash drop' $repo
    if ($r.Code -eq 3 -and $r.Err -and -not $r.Out) { Pass 'CLI: an ask without a remedy has nothing on stdout' }
    else { Fail "CLI: expected exit 3 and an empty stdout, got $($r.Code): '$($r.Out)'" }

    # Defect: the remedy does not reach Codex, or displaces the reason.
    foreach ($case in @(@('git clean -fd', $true), @('git stash drop', $false))) {
        $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $case[0] }; cwd = $repo } | ConvertTo-Json -Compress -Depth 5
        $e = Join-Path $script:Tmp 'codex-err'
        $payload | & pwsh -NoProfile -File $script:Codex 2> $e | Out-Null
        $code = $LASTEXITCODE
        $err = [IO.File]::ReadAllText($e)
        $hasLine = $err.Contains('To go on without the user, remove the concern and run the command again: ')
        $cli = Invoke-Cli $case[0] $repo
        $first = ($err -split "`r?`n")[0]
        if ($code -eq 2 -and $first -ceq $cli.Err -and $hasLine -eq $case[1]) { Pass "Codex: '$($case[0])' blocks with the reason first, remedy line: $($case[1])" }
        else { Fail "Codex: '$($case[0])' expected exit 2, the reason first and remedy line $($case[1]), got $code`: $err" }
    }
}
finally {
    Remove-Item Env:CLAUDE_LOG_DIR -ErrorAction SilentlyContinue
    $env:CLAUDE_GUARD_AUTO_PROFILE = $savedAutoProfile
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) {
    $script:Errors | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    exit 1
}
exit 0
