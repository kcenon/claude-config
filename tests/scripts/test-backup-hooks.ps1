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
    # Catches (#1091): the replace step failing on the empty project backup.
    Check ($r.Code -eq 0) 'the replace run succeeds'
    Check (Test-Path -LiteralPath (Join-Path $repo 'global' 'CLAUDE.md')) 'global/ is replaced and holds CLAUDE.md'
    Check (-not (Test-Path -LiteralPath (Join-Path $repo 'global' 'hooks'))) 'no global/hooks directory is created'

    # A home without hooks: the notice is about installed hooks only.
    Write-Host '[backup.ps1 without installed hooks]'
    $h2 = Join-Path $scratch 'home2'
    New-Item -ItemType Directory -Path (Join-Path $h2 '.claude') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $h2 '.claude' 'CLAUDE.md') -Value '# global'
    $r = Invoke-Backup $h2 @('1', 'n')
    Check ($r.Out -notmatch 'Hook scripts are not backed up') 'no hook notice when no hooks are installed'

    # ── Replace step (#1091) ─────────────────────────────────────
    # The backup owns the files it copies: global/{CLAUDE.md, conversation-
    # language.md, git-identity.md, token-management.md, settings.json},
    # project/CLAUDE.md, project/.claude/{settings.json, rules/, reference/,
    # skills/, commands/, agents/} and enterprise/{CLAUDE.md, rules/}. A
    # replace overwrites those at the same path and deletes nothing.

    # New-SeededCase <name>: a home with a global CLAUDE.md and a repository
    # that already holds sources the backup does not own and an old copy of
    # files it does own. Returns @{ Home; Repo; Backup }.
    function New-SeededCase {
        param([string]$Name)
        $c = Join-Path $scratch $Name
        New-Item -ItemType Directory -Path (Join-Path $c '.claude') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $c '.claude' 'CLAUDE.md') -Value '# global'
        $rr = Join-Path $c 'repo'
        $lib = Join-Path $rr 'adapters' 'claude' 'hooks' 'lib'
        New-Item -ItemType Directory -Force -Path (Join-Path $rr 'scripts'), $lib,
            (Join-Path $rr 'global' 'skills' 'demo'), (Join-Path $rr 'project' '.claude' 'rules'),
            (Join-Path $rr 'enterprise' 'rules') | Out-Null
        Copy-Item (Join-Path $RootDir 'scripts' 'backup.ps1') (Join-Path $rr 'scripts')
        Copy-Item (Join-Path $RootDir 'adapters' 'claude' 'hooks' 'lib' 'CommonHelpers.psm1') $lib
        Set-Content -LiteralPath (Join-Path $rr 'global' 'CLAUDE.md') -Value '# old'
        Set-Content -LiteralPath (Join-Path $rr 'global' '.claudeignore') -Value '*.log'
        Set-Content -LiteralPath (Join-Path $rr 'global' 'skills' 'demo' 'SKILL.md') -Value '# skill'
        Set-Content -LiteralPath (Join-Path $rr 'project' 'CLAUDE.md') -Value '# old'
        Set-Content -LiteralPath (Join-Path $rr 'project' 'AGENTS.md') -Value '# agents'
        Set-Content -LiteralPath (Join-Path $rr 'project' '.claude' 'rules' 'kept.md') -Value '# kept'
        Set-Content -LiteralPath (Join-Path $rr 'enterprise' 'CLAUDE.md') -Value '# enterprise'
        Set-Content -LiteralPath (Join-Path $rr 'enterprise' 'rules' 'policy.md') -Value '# policy'
        return @{ Home = $c; Repo = $rr; Backup = (Join-Path $rr 'scripts' 'backup.ps1') }
    }
    function Get-Line([string]$Path) { (Get-Content -LiteralPath $Path -TotalCount 1) }

    Write-Host '[backup.ps1 replace, global only]'
    $s = New-SeededCase 'global-only'
    $backup = $s.Backup
    $r = Invoke-Backup $s.Home @('1', 'y')
    $rd = $s.Repo
    Check ($r.Code -eq 0) 'the replace run succeeds'
    # Catches: a control that passes because global/ was not updated at all.
    Check ((Get-Line (Join-Path $rd 'global' 'CLAUDE.md')) -eq '# global') 'global/CLAUDE.md holds the new backup'
    # Catches: global/ replaced as a whole by the few files the backup holds.
    Check (Test-Path -LiteralPath (Join-Path $rd 'global' '.claudeignore')) 'global/.claudeignore is kept'
    Check (Test-Path -LiteralPath (Join-Path $rd 'global' 'skills' 'demo' 'SKILL.md')) 'global/skills is kept'
    # Catches: enterprise/ replaced by an empty rules/ on a run that backed up
    # no enterprise file, and reported as updated.
    Check ((Test-Path -LiteralPath (Join-Path $rd 'enterprise' 'CLAUDE.md')) -and
        (Test-Path -LiteralPath (Join-Path $rd 'enterprise' 'rules' 'policy.md'))) 'enterprise/ is kept'
    Check ($r.Out -notmatch 'Enterprise 백업 업데이트됨') 'no enterprise update is reported'
    # Catches: project/ touched or reported on a run that backed up no project
    # file (the empty .claude/rules/ the script creates up front counted as content).
    Check ((Test-Path -LiteralPath (Join-Path $rd 'project' 'AGENTS.md')) -and
        (Get-Line (Join-Path $rd 'project' 'CLAUDE.md')) -eq '# old') 'project/ is kept'
    Check ($r.Out -notmatch '프로젝트 백업 업데이트됨') 'no project update is reported'
    # Catches: the temporary backup or a staging directory left behind.
    Check (@(Get-ChildItem -LiteralPath $rd -Force | Where-Object { $_.Name -like 'backup_*' -or $_.Name -like '*.new*' }).Count -eq 0) 'no temporary or staging directory is left'

    Write-Host '[backup.ps1 replace, project with CLAUDE.md and .claude/]'
    $s = New-SeededCase 'project-full'
    $backup = $s.Backup
    $p = Join-Path $s.Home 'proj'
    New-Item -ItemType Directory -Path (Join-Path $p '.claude' 'rules') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $p 'CLAUDE.md') -Value '# project'
    Set-Content -LiteralPath (Join-Path $p '.claude' 'rules' 'new.md') -Value '# rule'
    Set-Content -LiteralPath (Join-Path $p '.claude' 'settings.json') -Value '{}'
    $r = Invoke-Backup $s.Home @('2', $p, 'y')
    $rd = $s.Repo
    Check ($r.Code -eq 0) 'the replace run succeeds'
    Check ((Get-Line (Join-Path $rd 'project' 'CLAUDE.md')) -eq '# project') 'project/CLAUDE.md holds the new backup'
    # Catches: a copy that skips the .claude/ dot directory.
    Check (Test-Path -LiteralPath (Join-Path $rd 'project' '.claude' 'rules' 'new.md')) 'project/.claude/rules/new.md is stored'
    Check (Test-Path -LiteralPath (Join-Path $rd 'project' '.claude' 'settings.json')) 'project/.claude/settings.json is stored'
    # Catches: project/ replaced as a whole by the backup.
    Check (Test-Path -LiteralPath (Join-Path $rd 'project' 'AGENTS.md')) 'project/AGENTS.md is kept'
    Check (Test-Path -LiteralPath (Join-Path $rd 'project' '.claude' 'rules' 'kept.md')) 'a stored rule the project no longer has is kept'
    # Catches: a project-only run that touches global/.
    Check (((Get-Line (Join-Path $rd 'global' 'CLAUDE.md')) -eq '# old') -and
        (Test-Path -LiteralPath (Join-Path $rd 'global' 'skills' 'demo' 'SKILL.md'))) 'global/ is kept'
    Check ($r.Out -match '프로젝트 백업 업데이트됨') 'the project update is reported'

    Write-Host '[backup.ps1 replace, project with .claude/ only]'
    $s = New-SeededCase 'project-dot-only'
    $backup = $s.Backup
    $p = Join-Path $s.Home 'proj'
    New-Item -ItemType Directory -Path (Join-Path $p '.claude' 'rules') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $p '.claude' 'rules' 'new.md') -Value '# rule'
    $r = Invoke-Backup $s.Home @('2', $p, 'y')
    $rd = $s.Repo
    # Catches: a project backup that holds only the hidden .claude/ directory
    # being treated as empty (backup.ps1 counted items without -Force), or
    # failing on the project/* glob (backup.sh).
    Check ($r.Code -eq 0) 'the replace run succeeds'
    Check (Test-Path -LiteralPath (Join-Path $rd 'project' '.claude' 'rules' 'new.md')) 'project/.claude/rules/new.md is stored'
    Check ($r.Out -match '프로젝트 백업 업데이트됨') 'the project update is reported'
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
