#!/usr/bin/env pwsh
#Requires -Version 7.0
<#
.SYNOPSIS
    scripts/clean-install.ps1 (#1112) in scratch HOMEs.
.DESCRIPTION
    PowerShell counterpart of tests/scripts/test-clean-install.sh: what the
    installer wrote for each tool and in ~/.agents is backed up and removed,
    edited or not, the installer runs again, and nothing outside the
    installer's paths changes. Every child runs with HOME and USERPROFILE set
    to a scratch directory and no CODEX_HOME, so the real ~/.claude, ~/.codex
    and ~/.agents are never read or written. PATH holds no directory with a
    real claude or codex. Each case names the defect it catches.
    Run: pwsh -NoProfile -File tests/scripts/test-clean-install.ps1
#>

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Installer = Join-Path $RootDir 'scripts' 'install.ps1'
$Cleaner = Join-Path $RootDir 'scripts' 'clean-install.ps1'

$script:Passed = 0
$script:Failed = 0
$script:Skipped = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL: $Label" -ForegroundColor Red }
    return $Condition
}

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "clean-install-ps1-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$pwshPath = (Get-Process -Id $PID).Path
$sep = [System.IO.Path]::PathSeparator
$saved = @{}
$envNames = 'HOME', 'USERPROFILE', 'PATH', 'CODEX_HOME', 'INSTALL_CODEX', 'INSTALL_TOOLS', 'UNINSTALL_TOOL',
    'INSTALL_GUARD_ASK_MODE', 'AGENT_LANGUAGE', 'CONTENT_LANGUAGE', 'CREATE_LOCAL', 'MANIFEST_PATH'
foreach ($name in $envNames) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }

# Invoke-Child <home> <script> <args> [-Stdin]: runs a script in a child pwsh
# whose home is <home>, from the scratch directory; returns @{ Code; Out }.
function Invoke-Child {
    param([string]$Home_, [string]$Script, [string[]]$ScriptArgs = @(), [string]$Stdin = '')
    $env:HOME = $Home_
    $env:USERPROFILE = $Home_
    Push-Location $scratch
    try {
        $out = $Stdin | & $pwshPath -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $out }
    } finally {
        Pop-Location
        foreach ($name in 'HOME', 'USERPROFILE') { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
}

function New-Home {
    param([string]$Name)
    $h = Join-Path $scratch "$Name home"
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

# Every file below <dir> with its hash, sorted; the caches pwsh and python
# keep in HOME are left out.
function Get-TreeDigest {
    param([string]$Dir)
    $root = (Resolve-Path -LiteralPath $Dir).Path.TrimEnd('/', '\')
    return (Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1) -replace '\\', '/'
        if (($rel -split '/')[0] -notin '.local', 'Library', '.cache', 'AppData') { "$rel $((Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash)" }
    } | Sort-Object) -join "`n"
}

function New-FakeCommand {
    param([string]$Dir, [string]$Name)
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $Dir "$Name.cmd") -Value "@echo off`r`necho $Name test`r`n"
    } else {
        $f = Join-Path $Dir $Name
        [System.IO.File]::WriteAllText($f, "#!/bin/sh`necho $Name test`n")
        & chmod +x $f
    }
}

# verify.ps1 compares the Windows settings profile; off Windows the deployed
# settings.json differs from it in permissions (see test-install-tools.ps1), so
# there the clean install counts as verified when that is the only difference.
function Test-Verified {
    param($Result)
    if ($Result.Out -notmatch 'Running scripts/verify\.ps1') { return $false }
    if ($IsWindows) { return $Result.Code -eq 0 }
    $diffs = @($Result.Out -split "`n" | Where-Object { $_ -match 'DIFF:|MISS:' -and $_ -notmatch 'DIFF: settings\.json' })
    return $diffs.Count -eq 0
}

function Get-JsonValue {
    param([string]$Path, [string]$Key)
    $doc = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
    return $doc[$Key]
}

function Set-JsonValue {
    param([string]$Path, [string]$Key, [string]$Value)
    $doc = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
    $doc[$Key] = $Value
    [System.IO.File]::WriteAllText($Path, ($doc | ConvertTo-Json -Depth 20))
}

try {
    $claudeBin = Join-Path $scratch 'claude-bin'
    $codexBin = Join-Path $scratch 'codex-bin'
    New-FakeCommand $claudeBin 'claude'
    New-FakeCommand $codexBin 'codex'
    $sysPath = @($saved['PATH'] -split [regex]::Escape([string]$sep) | Where-Object {
        $_ -and -not (Get-ChildItem -LiteralPath $_ -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -in 'codex', 'claude' })
    }) -join $sep
    foreach ($name in 'CODEX_HOME', 'INSTALL_CODEX', 'INSTALL_TOOLS', 'UNINSTALL_TOOL', 'INSTALL_GUARD_ASK_MODE', 'MANIFEST_PATH') {
        Remove-Item "Env:$name" -ErrorAction SilentlyContinue
    }
    $env:AGENT_LANGUAGE = 'english'
    $env:CONTENT_LANGUAGE = 'english'
    $env:CREATE_LOCAL = 'n'
    # Answers of install.ps1: "1" = global only, "n" = no npm packages.
    $answers = "1`nn`n"

    Write-Host '=== Claude Code and Codex, with drift (both tools) ==='
    $env:PATH = "$claudeBin$sep$codexBin$sep$sysPath"
    $hb = New-Home 'both'
    New-Item -ItemType Directory -Path (Join-Path $hb '.codex') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $hb '.codex' 'config.toml'), "model = `"mine`"`n")
    $r = Invoke-Child $hb $Installer @('-Tools', 'claude,codex') -Stdin $answers
    if (-not (Check ($r.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $hb '.codex' 'config.toml.claude-config'))) 'setup: install of both tools over a config.toml of the user''s')) { $r.Out | Write-Host }
    # A tracked file edited since the install, in ~/.claude and in ~/.agents.
    Add-Content -LiteralPath (Join-Path $hb '.claude' 'CLAUDE.md') -Value 'my edit'
    Add-Content -LiteralPath (Join-Path $hb '.agents' 'instructions.md') -Value 'my edit'
    # A file of the user's at a path the installer writes, not tracked (an
    # install from before the manifest).
    [System.IO.File]::WriteAllText((Join-Path $hb '.claude' 'commit-settings.md'), "my own commit settings`n")
    $mPath = Join-Path $hb '.claude' '.install-manifest.json'
    $m = Get-Content -LiteralPath $mPath -Raw | ConvertFrom-Json -AsHashtable
    $m['files'].Remove('commit-settings.md')
    [System.IO.File]::WriteAllText($mPath, ($m | ConvertTo-Json -Depth 10))
    # Files the installer writes outside a manifest.
    [System.IO.File]::WriteAllText((Join-Path $hb '.claude' 'settings.json.uninstalled'), "{`"old`": true}`n")
    [System.IO.File]::WriteAllText((Join-Path $hb '.claude' 'settings.json.uninstalled.20260101000000'), "{`"older`": true}`n")
    Set-JsonValue (Join-Path $hb '.claude' 'settings.json') 'model' 'opus-test'
    $settingsBefore = [System.IO.File]::ReadAllText((Join-Path $hb '.claude' 'settings.json'))
    # Files outside the installer's paths: sign-in, session, a skill and a hook
    # of the user's, Codex sign-in and session, a shared skill of the user's.
    $userFiles = @{
        '.claude.json'                    = "{`"signin`": 1}`n"
        '.claude/projects/p/session.jsonl' = "{`"turn`": 1}`n"
        '.claude/skills/my-skill/SKILL.md' = "---`nname: my-skill`n---`n"
        '.claude/hooks/my-hook.ps1'       = "# mine`n"
        '.codex/auth.json'                = "{`"token`": `"x`"}`n"
        '.codex/sessions/s.jsonl'         = "{`"turn`": 1}`n"
        '.agents/skills/mine/SKILL.md'    = "---`nname: mine`n---`n"
    }
    foreach ($f in $userFiles.Keys) {
        $p = Join-Path $hb $f
        New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
        [System.IO.File]::WriteAllText($p, $userFiles[$f])
    }
    $homeBefore = Get-TreeDigest $hb

    $r = Invoke-Child $hb $Cleaner @('-DryRun', '-Tools', 'claude,codex')
    # Defect: -DryRun removes, backs up or installs something.
    if (-not (Check ($r.Code -eq 0 -and $r.Out.Contains((Join-Path $hb '.claude' 'CLAUDE.md')) -and $r.Out -match 'Dry run: nothing was changed') '-DryRun exits 0 and lists the edited file')) { $r.Out | Write-Host }
    $null = Check ((Get-TreeDigest $hb) -ceq $homeBefore) '-DryRun changes no file of the home'
    # Defect: the list is built from a directory wildcard.
    $null = Check (-not ($r.Out -match 'projects[/\\]p|my-skill|my-hook|auth\.json|sessions[/\\]|skills[/\\]mine')) 'the list names no file of the user''s'

    $r = Invoke-Child $hb $Cleaner @('-Tools', 'claude,codex') -Stdin $answers
    # Defect: without -Yes and without a terminal the run goes on, or stops
    # without saying why.
    if (-not (Check ($r.Code -eq 1 -and $r.Out -match 'no terminal to ask on and -Yes was not given; nothing was changed') 'without -Yes and without a terminal it stops and says why')) { $r.Out | Write-Host }
    $null = Check ((Get-TreeDigest $hb) -ceq $homeBefore) '... and changes no file of the home'

    # ~/.agents is the last target, so a copy that fails there comes after the
    # copies of every Claude Code and Codex file. Windows: an open handle that
    # shares nothing; elsewhere: mode 000, which root still reads.
    $locked = Join-Path $hb '.agents' 'instructions.md'
    $isRoot = (-not $IsWindows) -and ((& id -u) -eq '0')
    if ($isRoot) {
        $script:Skipped++
        Write-Host '  SKIP: a failed backup (root reads a file of mode 000)'
    } else {
        $handle = $null
        if ($IsWindows) { $handle = [System.IO.File]::Open($locked, 'Open', 'Read', 'None') } else { & chmod 000 $locked }
        try {
            $r = Invoke-Child $hb $Cleaner @('-Yes', '-Tools', 'claude,codex', '-BackupDir', (Join-Path $scratch 'backup-fail')) -Stdin $answers
        } finally {
            if ($handle) { $handle.Dispose() } else { & chmod 644 $locked }
        }
        # Defect: a file is removed before every backup has succeeded.
        if (-not (Check ($r.Code -eq 1 -and $r.Out -match 'nothing was removed' -and (Test-Path -LiteralPath (Join-Path $scratch 'backup-fail' 'claude' 'CLAUDE.md'))) 'a failed backup stops the run before the first removal')) { $r.Out | Write-Host }
        $null = Check ((Get-TreeDigest $hb) -ceq $homeBefore) '... and changes no file of the home'
    }

    $r = Invoke-Child $hb $Cleaner @('-Yes', '-Tools', 'claude,codex') -Stdin $answers
    if (-not (Check (Test-Verified $r) 'the clean install runs verify, which passes')) { $r.Out | Write-Host }
    $bk = @(Get-ChildItem -LiteralPath (Join-Path $hb '.agents' 'backups') -Directory -Filter 'clean-install-*' -ErrorAction SilentlyContinue) | Select-Object -First 1
    $null = Check ($bk -and (Test-Path -LiteralPath (Join-Path $bk.FullName 'claude')) -and (Test-Path -LiteralPath (Join-Path $bk.FullName 'codex')) -and (Test-Path -LiteralPath (Join-Path $bk.FullName 'agents'))) 'the backup is in ~/.agents/backups/clean-install-<timestamp>/'
    $bk = if ($bk) { $bk.FullName } else { Join-Path $scratch 'missing' }
    $read = { param($p) if (Test-Path -LiteralPath $p -PathType Leaf) { [System.IO.File]::ReadAllText($p) } else { '' } }
    # Defect: an edited tracked file, or a file of the user's at an installer
    # path, survives the clean install (a reinstall keeps both).
    $null = Check ((Get-FileHash -LiteralPath (Join-Path $hb '.claude' 'CLAUDE.md')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $RootDir 'global' 'CLAUDE.md')).Hash -and -not ((& $read (Join-Path $hb '.agents' 'instructions.md')) -match 'my edit')) 'the edited tracked files hold the installer''s version'
    $null = Check ((Get-FileHash -LiteralPath (Join-Path $hb '.claude' 'commit-settings.md')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $RootDir 'global' 'commit-settings.md')).Hash) 'the untracked file at an installer path holds the installer''s version'
    $null = Check ((Get-FileHash -LiteralPath (Join-Path $hb '.codex' 'config.toml')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $RootDir 'adapters' 'codex' 'config' 'config.windows.toml')).Hash -and -not (Test-Path -LiteralPath (Join-Path $hb '.codex' 'config.toml.claude-config')) -and -not (Test-Path -LiteralPath (Join-Path $hb '.codex' 'hooks.json.claude-config'))) 'config.toml is the template and no side file is left'
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hb '.claude' 'settings.json.uninstalled')) -and -not (Test-Path -LiteralPath (Join-Path $hb '.claude' 'settings.json.uninstalled.20260101000000'))) 'settings.json.uninstalled and its dated copy are removed'
    # Defect: a removed file is not in the backup, or not under its own path.
    $null = Check (((& $read (Join-Path $bk 'claude' 'CLAUDE.md')) -match 'my edit') -and ((& $read (Join-Path $bk 'agents' 'instructions.md')) -match 'my edit') -and ((& $read (Join-Path $bk 'claude' 'commit-settings.md')) -match 'my own commit settings') -and ((& $read (Join-Path $bk 'codex' 'config.toml')) -match 'mine') -and (Test-Path -LiteralPath (Join-Path $bk 'codex' 'config.toml.claude-config')) -and (Test-Path -LiteralPath (Join-Path $bk 'claude' 'settings.json.uninstalled.20260101000000')) -and (Test-Path -LiteralPath (Join-Path $bk 'claude' '.install-manifest.json'))) 'each previous file is in the backup under its path'
    $null = Check ((& $read (Join-Path $bk 'claude' 'settings.json')) -ceq $settingsBefore) 'settings.json is in the backup as it was'
    # Defect: the user's own settings keys are lost without -ResetSettings.
    $null = Check ((Get-JsonValue (Join-Path $hb '.claude' 'settings.json') 'model') -ceq 'opus-test') 'without -ResetSettings the user''s own key is carried over'
    # Defect: a file outside the installer's paths is changed or removed.
    $same = @($userFiles.Keys | Where-Object { (& $read (Join-Path $hb $_)) -cne $userFiles[$_] }).Count -eq 0
    $null = Check $same 'every file outside the installer''s paths is byte-identical'

    Write-Host ''
    Write-Host '=== Claude Code only, with -ResetSettings ==='
    $env:PATH = "$claudeBin$sep$sysPath"
    $ha = New-Home 'claude'
    $r = Invoke-Child $ha $Installer @('-Tools', 'claude') -Stdin $answers
    Set-JsonValue (Join-Path $ha '.claude' 'settings.json') 'model' 'opus-test'
    $bkc = Join-Path $scratch 'backup-claude'
    $r = Invoke-Child $ha $Cleaner @('-Yes', '-Tools', 'claude', '-ResetSettings', '-BackupDir', $bkc) -Stdin $answers
    if (-not (Check (Test-Verified $r) 'the clean install runs verify, which passes')) { $r.Out | Write-Host }
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $ha '.codex'))) 'no Codex home is written'
    # Defect: -ResetSettings keeps the user's keys, or loses them without a backup.
    $null = Check ($null -eq (Get-JsonValue (Join-Path $ha '.claude' 'settings.json') 'model')) '-ResetSettings drops the user''s own key'
    $null = Check ((Get-JsonValue (Join-Path $bkc 'claude' 'settings.json') 'model') -ceq 'opus-test') '... which stays in the backup'
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $ha '.agents' 'backups')) -and (Test-Path -LiteralPath (Join-Path $bkc 'agents' 'instructions.md'))) '-BackupDir is used instead of ~/.agents/backups'

    Write-Host ''
    Write-Host '=== Codex CLI only ==='
    $env:PATH = "$codexBin$sep$sysPath"
    $hc = New-Home 'codex'
    $r = Invoke-Child $hc $Installer @('-Tools', 'codex')
    Add-Content -LiteralPath (Join-Path $hc '.codex' 'config.toml') -Value "`n[hooks.state.`"x:pre_tool_use:0:0`"]`ntrusted_hash = `"abc`""
    $r = Invoke-Child $hc $Cleaner @('-Yes', '-Tools', 'codex')
    if (-not (Check ($r.Code -eq 0 -and $r.Out -match 'Running scripts/verify\.ps1') 'the clean install exits 0 (verify passes)')) { $r.Out | Write-Host }
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hc '.claude'))) 'no ~/.claude is written'
    # Defect: config.toml with a trust record is kept, as a reinstall keeps it.
    $oldConfig = @(Get-ChildItem -LiteralPath (Join-Path $hc '.agents' 'backups') -Recurse -File -Filter 'config.toml' -ErrorAction SilentlyContinue) | Select-Object -First 1
    $null = Check ((Get-FileHash -LiteralPath (Join-Path $hc '.codex' 'config.toml')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $RootDir 'adapters' 'codex' 'config' 'config.windows.toml')).Hash -and $oldConfig -and ([System.IO.File]::ReadAllText($oldConfig.FullName) -match 'trusted_hash')) 'config.toml is the template again, the old one in the backup'
    $null = Check ($r.Out -match 'trust the hook again') 'the run says the hook must be trusted again'

    Write-Host ''
    Write-Host '=== Both installed, -Tools codex ==='
    $env:PATH = "$claudeBin$sep$codexBin$sep$sysPath"
    $hd = New-Home 'drop-claude'
    $r = Invoke-Child $hd $Installer @('-Tools', 'claude,codex') -Stdin $answers
    $settingsDrop = [System.IO.File]::ReadAllText((Join-Path $hd '.claude' 'settings.json'))
    $bkd = Join-Path $scratch 'backup-drop'
    $r = Invoke-Child $hd $Cleaner @('-Yes', '-Tools', 'codex', '-BackupDir', $bkd)
    if (-not (Check ($r.Code -eq 0 -and $r.Out -match 'Running scripts/verify\.ps1') 'the clean install exits 0 (verify passes)')) { $r.Out | Write-Host }
    # Defect: Claude Code is removed and not installed again, but settings.json
    # stays and registers the hooks just removed.
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hd '.claude' 'settings.json')) -and $r.Out -match 'Claude Code is not installed again, and it registers the hooks') '~/.claude/settings.json is removed, the list says why'
    $null = Check ((& $read (Join-Path $bkd 'claude' 'settings.json')) -ceq $settingsDrop) '... and is in the backup as it was'
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hd '.claude' 'CLAUDE.md')) -and -not (Test-Path -LiteralPath (Join-Path $hd '.claude' 'hooks')) -and -not (Test-Path -LiteralPath (Join-Path $hd '.claude' '.install-manifest.json'))) 'the Claude Code install files are gone'
    $null = Check ((Test-Path -LiteralPath (Join-Path $hd '.codex' '.install-manifest.json')) -and (Test-Path -LiteralPath (Join-Path $hd '.codex' 'hooks.json'))) 'Codex is installed again'

    Write-Host ''
    Write-Host '=== Codex settings of the user''s, never installed here, -Tools claude ==='
    $hf = New-Home 'codex-own'
    $codexOwn = @{
        'config.toml'                = "model = `"mine`"`n"
        'AGENTS.md'                  = "# my Codex rules`n"
        'rules/default.rules'        = "prefix_rule(pattern = [`"ls`"], decision = `"allow`")`n"
        'agents/code-reviewer.toml'  = "name = `"code-reviewer`"`n"
    }
    foreach ($f in $codexOwn.Keys) {
        $p = Join-Path $hf '.codex' $f
        New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
        [System.IO.File]::WriteAllText($p, $codexOwn[$f])
    }
    $codexBefore = Get-TreeDigest (Join-Path $hf '.codex')
    $r = Invoke-Child $hf $Cleaner @('-Yes', '-Tools', 'claude') -Stdin $answers
    if (-not (Check (Test-Verified $r) 'the clean install runs verify, which passes')) { $r.Out | Write-Host }
    # Defect (#1120): a file of the tool's own at an installer path counts the
    # tool as installed, so files this repository never wrote are removed and
    # nothing is installed in their place.
    $null = Check ($r.Out -match 'Codex CLI .* installed: no  -> nothing installed, left alone' -and $r.Out -notmatch 'WARNING: Codex CLI') 'Codex, never installed here, is reported as left alone'
    $null = Check ((Get-TreeDigest (Join-Path $hf '.codex')) -ceq $codexBefore) 'every file under ~/.codex is byte-identical'
    $null = Check (@(Get-ChildItem -LiteralPath (Join-Path $hf '.agents' 'backups') -Recurse -Directory -Filter 'codex' -ErrorAction SilentlyContinue).Count -eq 0) 'nothing of Codex is in the backup'

    Write-Host ''
    Write-Host '=== Codex installed over a config.toml of the user''s, -Tools claude ==='
    $hg = New-Home 'drop-codex'
    New-Item -ItemType Directory -Path (Join-Path $hg '.codex') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $hg '.codex' 'config.toml'), "model = `"mine`"`n")
    $r = Invoke-Child $hg $Installer @('-Tools', 'claude,codex') -Stdin $answers
    $bkg = Join-Path $scratch 'backup-drop-codex'
    $r = Invoke-Child $hg $Cleaner @('-Yes', '-Tools', 'claude', '-BackupDir', $bkg) -Stdin $answers
    if (-not (Check (Test-Verified $r) 'the clean install runs verify, which passes')) { $r.Out | Write-Host }
    # Defect (#1120): a tool left out of -Tools loses the file of the user's
    # that the installer kept at its path, and nothing replaces it.
    $null = Check (((& $read (Join-Path $hg '.codex' 'config.toml')) -ceq "model = `"mine`"`n") -and $r.Out.Contains('config.toml (not installed by this repository')) 'the user''s config.toml is byte-identical and listed as left in place'
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hg '.codex' '.install-manifest.json')) -and -not (Test-Path -LiteralPath (Join-Path $hg '.codex' 'hooks.json')) -and -not (Test-Path -LiteralPath (Join-Path $hg '.codex' 'config.toml.claude-config')) -and (Test-Path -LiteralPath (Join-Path $bkg 'codex' 'config.toml.claude-config'))) 'the files this repository installed for Codex are removed, into the backup'
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $bkg 'codex' 'config.toml'))) '... and the user''s config.toml is not in the backup'

    Write-Host ''
    Write-Host '=== A home with no install ==='
    $env:PATH = "$claudeBin$sep$sysPath"
    $he = New-Home 'empty'
    $r = Invoke-Child $he $Cleaner @('-Yes') -Stdin $answers
    # Defect: an empty home fails, or ends as anything but a normal install.
    if (-not (Check ((Test-Verified $r) -and (Test-Path -LiteralPath (Join-Path $he '.claude' '.install-manifest.json')) -and (Test-Path -LiteralPath (Join-Path $he '.agents' '.install-manifest.json'))) 'it ends as a normal install (verify passes)')) { $r.Out | Write-Host }
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $he '.agents' 'backups')) -and $r.Out -match 'nothing to back up') 'there is nothing to back up, so no backup directory'
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed, $($script:Skipped) skipped ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
