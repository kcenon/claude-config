#!/usr/bin/env pwsh
#Requires -Version 7.0
# Test suite for the CLI contract of the PowerShell core guards in core/guards/
# (#1077): a command string in, no hook payload; exit 0 allow, exit 2 block,
# exit 3 ask; a block or an ask carries a non-empty reason on stderr.
# Run: pwsh tests/hooks/test-core-guards.ps1
#
# Each case names the defect it catches. The rules themselves are pinned by the
# hook suites (test-dangerous-command-guard.ps1, test-bash-sensitive-read-guard.ps1,
# test-bash-guard-dispatcher.ps1); this suite pins only what the CLI adds.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
$script:CoreDir = Join-Path $script:RepoRoot 'core' 'guards'
$script:AdapterDir = Join-Path $script:RepoRoot 'adapters' 'claude' 'hooks'
$script:Passed = 0
$script:Failed = 0
$script:Errors = [System.Collections.Generic.List[string]]::new()

$script:Tmp = Join-Path ([System.IO.Path]::GetTempPath()) "core-guards-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $script:Tmp -Force | Out-Null
$script:OutFile = Join-Path $script:Tmp 'out'
$script:ErrFile = Join-Path $script:Tmp 'err'

function Pass { param([string]$Label) $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
function Fail {
    param([string]$Label)
    $script:Failed++
    $script:Errors.Add("FAIL: $Label")
    Write-Host "  FAIL: $Label" -ForegroundColor Red
}

# Invoke-Cli <guard file> <args...>: runs the core guard as a CLI in its own
# pwsh, returns exit code, stdout and stderr.
function Invoke-Cli {
    param([string]$Guard, [string[]]$CliArgs = @())
    & pwsh -NoProfile -File $Guard @CliArgs 1> $script:OutFile 2> $script:ErrFile
    $code = $LASTEXITCODE
    return [pscustomobject]@{
        Code = $code
        Out  = ([System.IO.File]::ReadAllText($script:OutFile)).Trim()
        Err  = ([System.IO.File]::ReadAllText($script:ErrFile)).Trim()
    }
}

# Assert-Verdict <result> <label> <exit code> <stderr substring, '' = must be empty>
function Assert-Verdict {
    param($Result, [string]$Label, [int]$Code, [string]$ErrPart)
    if ($Result.Code -ne $Code) {
        Fail "$Label - exit $($Result.Code), expected $Code (stderr: $($Result.Err))"
    } elseif ($ErrPart -eq '' -and $Result.Err -ne '') {
        Fail "$Label - stderr should be empty, got: $($Result.Err)"
    } elseif ($ErrPart -ne '' -and $Result.Err -eq '') {
        Fail "$Label - exit $($Result.Code) with an empty reason on stderr"
    } elseif ($ErrPart -ne '' -and -not $Result.Err.Contains($ErrPart)) {
        Fail "$Label - stderr lacks '$ErrPart': $($Result.Err)"
    } else {
        Pass $Label
    }
}

# The permissionDecisionReason the Claude entry gives for the same command.
function Get-HookReason {
    param([string]$Hook, [string]$Command, [string]$Cwd)
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $Command }; cwd = $Cwd } | ConvertTo-Json -Compress -Depth 5
    $env:CLAUDE_LOG_DIR = Join-Path $script:Tmp 'logs'
    try {
        $json = $payload | & pwsh -NoProfile -File $Hook 2>$null | Out-String
    } finally {
        Remove-Item Env:CLAUDE_LOG_DIR -ErrorAction SilentlyContinue
    }
    if (-not $json.Trim()) { return '' }
    return [string]($json | ConvertFrom-Json).hookSpecificOutput.permissionDecisionReason
}

try {
    $dcg = Join-Path $script:CoreDir 'dangerous-command-guard.ps1'
    Write-Host '=== dangerous-command-guard.ps1 (core CLI) ==='

    # Defect: the CLI treats a harmless command as a verdict, or prints noise.
    $r = Invoke-Cli $dcg @('ls -la', $script:RepoRoot)
    Assert-Verdict $r 'allow: ls exits 0, stderr empty' 0 ''
    if ($r.Out -eq '') { Pass 'allow: ls prints nothing on stdout' } else { Fail "allow: ls printed on stdout: $($r.Out)" }

    # Defect: a deny loses its reason (exit 2 with empty stderr does not block
    # on Codex) or is collapsed into an ask.
    $r = Invoke-Cli $dcg @('git push origin main', $script:RepoRoot)
    Assert-Verdict $r 'block: push to main exits 2 with the reason' 2 "Direct push to protected branch 'main'"

    # Defect: an ask is collapsed into a block (2) or an allow (0).
    $r = Invoke-Cli $dcg @('git clean -fd', $script:RepoRoot)
    Assert-Verdict $r 'ask: git clean -f exits 3 with the reason' 3 'git clean -f permanently deletes untracked files'

    # Defect: the CLI and the Claude entry disagree on the reason.
    $hookReason = Get-HookReason (Join-Path $script:AdapterDir 'dangerous-command-guard.ps1') 'git clean -fd' $script:RepoRoot
    if ($hookReason -and $hookReason -eq $r.Err) {
        Pass "ask: CLI reason equals the Claude entry's permissionDecisionReason"
    } else {
        Fail "ask: CLI reason '$($r.Err)' differs from hook reason '$hookReason'"
    }

    # Defect: the <cwd> argument is ignored. The same relative path leaves the
    # work tree from the top level but stays inside it from a subdirectory.
    $repo = Join-Path $script:Tmp 'repo'
    New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
    & git -C $repo init -q
    $r = Invoke-Cli $dcg @('rm -rf ../x', $repo)
    Assert-Verdict $r 'cwd: rm -rf ../x from the top level asks' 3 'reaches the repository top level or outside the work tree'
    $r = Invoke-Cli $dcg @('rm -rf ../x', (Join-Path $repo 'sub'))
    Assert-Verdict $r 'cwd: rm -rf ../x from a subdirectory is allowed' 0 ''

    # Defect: no command fails open.
    $r = Invoke-Cli $dcg @()
    Assert-Verdict $r 'no argument: exits 2 with a usage reason' 2 'usage: dangerous-command-guard.ps1'

    # Defect: the installed Claude entry cannot find its core guard in
    # hooks/guards/ and denies everything.
    $inst = Join-Path $script:Tmp 'inst' 'hooks'
    New-Item -ItemType Directory -Path (Join-Path $inst 'guards'), (Join-Path $inst 'lib') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $script:AdapterDir 'dangerous-command-guard.ps1') -Destination $inst
    Copy-Item -LiteralPath (Join-Path $script:AdapterDir 'lib' 'CommonHelpers.psm1') -Destination (Join-Path $inst 'lib')
    Copy-Item -LiteralPath $dcg -Destination (Join-Path $inst 'guards')
    $instReason = Get-HookReason (Join-Path $inst 'dangerous-command-guard.ps1') 'git clean -fd' $script:RepoRoot
    if ($instReason -like 'git clean -f permanently deletes untracked files*') {
        Pass 'installed layout: the entry dot-sources hooks/guards/ and asks'
    } else {
        Fail "installed layout: expected the git clean ask, got '$instReason'"
    }

    # Defect: an entry without its core guard fails open.
    Remove-Item -LiteralPath (Join-Path $inst 'guards' 'dangerous-command-guard.ps1')
    $missReason = Get-HookReason (Join-Path $inst 'dangerous-command-guard.ps1') 'ls' $script:RepoRoot
    if ($missReason -like '*core guard missing*') {
        Pass 'core guard missing: the entry denies with a reason'
    } else {
        Fail "core guard missing: expected a deny naming the missing core guard, got '$missReason'"
    }

    Write-Host ''
    Write-Host '=== bash-sensitive-read-guard.ps1 (core CLI) ==='
    $bsrg = Join-Path $script:CoreDir 'bash-sensitive-read-guard.ps1'

    # Defect: a read of a secret file is let through or blocked without a reason.
    $r = Invoke-Cli $bsrg @('cat .env')
    Assert-Verdict $r 'block: cat .env exits 2 with the reason' 2 'Bash read of sensitive file blocked'
    # Defect: an ordinary command is blocked.
    $r = Invoke-Cli $bsrg @('ls -la')
    Assert-Verdict $r 'allow: ls exits 0' 0 ''
    $r = Invoke-Cli $bsrg @()
    Assert-Verdict $r 'no argument: exits 2 with a usage reason' 2 'usage: bash-sensitive-read-guard.ps1'

    Write-Host ''
    Write-Host '=== shell-env-secret-guard.ps1 (core CLI) ==='
    $sesg = Join-Path $script:CoreDir 'shell-env-secret-guard.ps1'

    # Defect: printing a secret variable is let through or blocked silently.
    $r = Invoke-Cli $sesg @('echo $GITHUB_TOKEN')
    Assert-Verdict $r 'block: echo $GITHUB_TOKEN exits 2 with the reason' 2 'refusing to print a secret-bearing env var'
    # Defect: the warn tier (allow with a note) is turned into a block, or its
    # note is lost. It must exit 0 with the note on stdout, not stderr.
    $r = Invoke-Cli $sesg @('printenv')
    Assert-Verdict $r 'warn: printenv exits 0, stderr empty' 0 ''
    if ($r.Out -like '*dumps the full environment*') { Pass 'warn: printenv puts the note on stdout' } else { Fail "warn: printenv note missing from stdout: '$($r.Out)'" }
    $r = Invoke-Cli $sesg @()
    Assert-Verdict $r 'no argument: exits 2 with a usage reason' 2 'usage: shell-env-secret-guard.ps1'

    Write-Host ''
    Write-Host '=== merge-gate-guard.ps1 (core CLI) ==='
    $mgg = Join-Path $script:CoreDir 'merge-gate-guard.ps1'

    # Stub gh first on PATH: the guard runs `gh pr checks <n> --json ...`.
    $bin = Join-Path $script:Tmp 'bin'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $bin 'gh.cmd') -Value "@echo off`r`nif `"%MOCK_MODE%`"==`"pass`" (echo [{`"bucket`":`"pass`",`"name`":`"build`",`"state`":`"COMPLETED`"}]) else (echo [{`"bucket`":`"fail`",`"name`":`"build`",`"state`":`"FAILURE`"}])`r`n"
    } else {
        $stub = Join-Path $bin 'gh'
        # The here-string has this file's line ends, which are CRLF in a
        # checkout; a CR after the interpreter line stops the stub from starting.
        Set-Content -LiteralPath $stub -Value (@'
#!/bin/sh
if [ "$MOCK_MODE" = pass ]; then
    echo '[{"bucket":"pass","name":"build","state":"COMPLETED"}]'
else
    echo '[{"bucket":"fail","name":"build","state":"FAILURE"}]'
fi
'@ -replace "`r", '')
        & chmod +x $stub
    }
    $origPath = $env:PATH
    $env:PATH = "$bin$([System.IO.Path]::PathSeparator)$origPath"
    try {
        # Defect: a merge with a failing check is let through, or blocked
        # without a reason.
        $env:MOCK_MODE = 'fail'
        $r = Invoke-Cli $mgg @('gh pr merge 42 --squash')
        Assert-Verdict $r 'block: failing check exits 2 with the reason' 2 'Merge blocked by ABSOLUTE CI GATE'
        # Defect: a merge with every check passing is blocked.
        $env:MOCK_MODE = 'pass'
        $r = Invoke-Cli $mgg @('gh pr merge 42 --squash')
        Assert-Verdict $r 'allow: passing checks exit 0' 0 ''
    } finally {
        $env:PATH = $origPath
        Remove-Item Env:MOCK_MODE -ErrorAction SilentlyContinue
    }
    # Defect: no command fails open.
    $r = Invoke-Cli $mgg @()
    Assert-Verdict $r 'no argument: exits 2 with a usage reason' 2 'usage: merge-gate-guard.ps1'
} finally {
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Errors.Count -gt 0) {
    Write-Host ''
    foreach ($err in $script:Errors) {
        Write-Host "  $err"
    }
    exit 1
}
exit 0
