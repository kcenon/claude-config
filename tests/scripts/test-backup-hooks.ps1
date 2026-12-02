#!/usr/bin/env pwsh
#Requires -Version 7.0
<#
.SYNOPSIS
    scripts/backup.ps1 and installed hook scripts (#1089).
.DESCRIPTION
    A backup run on a home with installed hooks copies no hook script into the
    repository and says so. The backup runs in a scratch copy of the script
    with a scratch home, so the working tree is not written. Each case names
    the defect it catches.
    Run: pwsh -NoProfile -File tests/scripts/test-backup-hooks.ps1
#>

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$script:Passed = 0
$script:Failed = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL: $Label" -ForegroundColor Red }
}

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "backup-hooks-ps1-$([guid]::NewGuid())"
$pwshPath = (Get-Process -Id $PID).Path
$savedHome = $env:HOME
$savedProfile = $env:USERPROFILE

try {
    # A scratch "repository": backup.ps1 writes beside its own scripts/ directory.
    $repo = Join-Path $scratch 'repo'
    $libDir = Join-Path $repo 'adapters' 'claude' 'hooks' 'lib'
    New-Item -ItemType Directory -Path (Join-Path $repo 'scripts'), $libDir -Force | Out-Null
    Copy-Item (Join-Path $RootDir 'scripts' 'backup.ps1') (Join-Path $repo 'scripts')
    Copy-Item (Join-Path $RootDir 'adapters' 'claude' 'hooks' 'lib' 'CommonHelpers.psm1') $libDir
    $backup = Join-Path $repo 'scripts' 'backup.ps1'

    # Invoke-Backup <home> <answers>: runs backup.ps1 in a child pwsh whose home
    # is <home>, with the answers on stdin; returns @{ Code; Out }.
    function Invoke-Backup {
        param([string]$HomeDir, [string[]]$Answers)
        $env:HOME = $HomeDir
        $env:USERPROFILE = $HomeDir
        $out = ($Answers | & $pwshPath -NoProfile -File $backup 2>&1 | Out-String)
        return @{ Code = $LASTEXITCODE; Out = $out }
    }

    # A home as the installer leaves it: entries, core guards and libraries.
    $h = Join-Path $scratch 'home'
    $hooks = Join-Path $h '.claude' 'hooks'
    New-Item -ItemType Directory -Path (Join-Path $hooks 'guards'), (Join-Path $hooks 'lib') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $h '.claude' 'CLAUDE.md') -Value '# global'
    Set-Content -LiteralPath (Join-Path $hooks 'dangerous-command-guard.sh') -Value '# edited by the user'
    Set-Content -LiteralPath (Join-Path $hooks 'dangerous-command-guard.ps1') -Value '# edited by the user'
    Set-Content -LiteralPath (Join-Path $hooks 'guards' 'merge-gate-guard.sh') -Value '# core'

    # Type 1 (global only), keeping the timestamped backup ("n").
    Write-Host '[backup.ps1 with installed hooks, timestamped backup kept]'
    $r = Invoke-Backup $h @('1', 'n')
    $written = @(Get-ChildItem -LiteralPath $repo -Recurse -Force |
        Where-Object { $_.FullName -notlike (Join-Path $repo 'adapters' '*') -and $_.FullName -notlike (Join-Path $repo 'scripts' '*') })
    # Catches: the run failing once the hooks block is gone.
    Check ($r.Code -eq 0) 'the backup run succeeds'
    # Catches: a control that passes because the global backup did not run at all.
    Check (@($written | Where-Object { $_.Name -eq 'CLAUDE.md' -and $_.Directory.Name -eq 'global' }).Count -eq 1) 'CLAUDE.md is backed up'
    # Catches: hooks copied back into a directory nothing installs from.
    Check (@($written | Where-Object { $_.Name -eq 'hooks' }).Count -eq 0) 'no hooks directory is created in the backup'
    Check (@($written | Where-Object { $_.Name -like '*-guard.*' }).Count -eq 0) 'no hook script is copied anywhere in the backup'
    # Catches: hooks dropped without telling the user where an edit belongs.
    Check ($r.Out -match 'Hook scripts are not backed up') 'the output says hooks are not backed up'
    Check ($r.Out -match 'verify\.ps1' -and $r.Out -match 'adapters/claude/hooks' -and $r.Out -match 'core/guards') 'the output names verify and the source directories'

    # Type 1, replacing the stored backup ("y").
    Write-Host '[backup.ps1 with installed hooks, stored backup replaced]'
    $r = Invoke-Backup $h @('1', 'y')
    Check (Test-Path -LiteralPath (Join-Path $repo 'global' 'CLAUDE.md')) 'global/ is replaced and holds CLAUDE.md'
    Check (-not (Test-Path -LiteralPath (Join-Path $repo 'global' 'hooks'))) 'no global/hooks directory is created'

    # A home without hooks: the notice is about installed hooks only.
    Write-Host '[backup.ps1 without installed hooks]'
    $h2 = Join-Path $scratch 'home2'
    New-Item -ItemType Directory -Path (Join-Path $h2 '.claude') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $h2 '.claude' 'CLAUDE.md') -Value '# global'
    $r = Invoke-Backup $h2 @('1', 'n')
    Check ($r.Out -notmatch 'Hook scripts are not backed up') 'no hook notice when no hooks are installed'
}
finally {
    $env:HOME = $savedHome
    $env:USERPROFILE = $savedProfile
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $script:Passed passed, $script:Failed failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
