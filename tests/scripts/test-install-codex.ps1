#!/usr/bin/env pwsh
#Requires -Version 7.0
<#
.SYNOPSIS
    The Codex CLI target of scripts/install.ps1 and scripts/verify.ps1 (#1078).
.DESCRIPTION
    Runs install.ps1 with INSTALL_CODEX against an isolated scratch HOME and
    checks what the target installs and registers, what it leaves alone
    (~/.claude, config.toml, a hooks.json it did not write), what verify.ps1
    reports, and that a Claude-only install is the same with the target
    present in the repository. Each case names the defect it catches.
    Run: pwsh -NoProfile -File tests/scripts/test-install-codex.ps1
#>

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Installer = Join-Path $RootDir 'scripts' 'install.ps1'
$Verifier = Join-Path $RootDir 'scripts' 'verify.ps1'
$AskNote = 'the user has to run it in their own terminal'

$script:Passed = 0
$script:Failed = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL: $Label" -ForegroundColor Red }
}

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "install-codex-ps1-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$pwshPath = (Get-Process -Id $PID).Path
$saved = @{}
foreach ($name in 'HOME', 'USERPROFILE', 'PATH', 'CODEX_HOME', 'INSTALL_CODEX', 'AGENT_LANGUAGE', 'CONTENT_LANGUAGE', 'CREATE_LOCAL') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}

# Invoke-Child <home> <script> <args> [-InstallCodex] [-Stdin]: runs a script in
# a child pwsh whose home is <home>; returns @{ Code; Out }.
function Invoke-Child {
    param([string]$Home_, [string]$Script, [string[]]$ScriptArgs = @(), [string]$InstallCodex = '', [string]$Stdin = '')
    $env:HOME = $Home_
    $env:USERPROFILE = $Home_
    Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue
    if ($InstallCodex) { $env:INSTALL_CODEX = $InstallCodex } else { Remove-Item Env:INSTALL_CODEX -ErrorAction SilentlyContinue }
    try {
        $out = $Stdin | & $pwshPath -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $out }
    } finally {
        foreach ($name in 'HOME', 'USERPROFILE') { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
}

# The text of a file without BOM and CR, as verify compares it.
function Get-CodexText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return ([System.IO.File]::ReadAllText($Path)).TrimStart([char]0xFEFF).Replace("`r`n", "`n")
}

function New-Home {
    param([string]$Name)
    # A space in the path: the registered command must keep it one word.
    $h = Join-Path $scratch "$Name home"
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

function Get-TreeDigest {
    param([string]$Dir)
    $root = (Resolve-Path -LiteralPath $Dir).Path
    return (Get-ChildItem -LiteralPath $Dir -Recurse -File | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($root.Length)) $((Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash)"
    }) -join "`n"
}

try {
    # Fake claude and npm, as the other installer suites use.
    $fakeBin = Join-Path $scratch 'bin'
    New-Item -ItemType Directory -Path $fakeBin -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $fakeBin 'claude.cmd') -Value "@echo off`r`necho claude test`r`n"
        Set-Content -LiteralPath (Join-Path $fakeBin 'npm.cmd') -Value "@echo off`r`nexit /b 0`r`n"
    } else {
        Set-Content -LiteralPath (Join-Path $fakeBin 'claude') -Value ("#!/bin/sh`necho claude test`n" -replace "`r", '')
        Set-Content -LiteralPath (Join-Path $fakeBin 'npm') -Value ("#!/bin/sh`nexit 0`n" -replace "`r", '')
        & chmod +x (Join-Path $fakeBin 'claude') (Join-Path $fakeBin 'npm')
    }
    # Since #1083 an install without a tool selection installs the tools found
    # on the machine, so a directory holding a real codex or claude is left
    # out of PATH.
    $sep = [System.IO.Path]::PathSeparator
    $kept = @($saved['PATH'] -split [regex]::Escape([string]$sep) | Where-Object {
        $_ -and -not (Get-ChildItem -LiteralPath $_ -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -in 'codex', 'claude' })
    })
    $env:PATH = (@($fakeBin) + $kept) -join $sep
    Remove-Item Env:INSTALL_TOOLS -ErrorAction SilentlyContinue
    $env:AGENT_LANGUAGE = 'english'
    $env:CONTENT_LANGUAGE = 'english'

    Write-Host '=== install.ps1 with INSTALL_CODEX=only ==='
    $h = New-Home 'only'
    $codex = Join-Path $h '.codex'
    New-Item -ItemType Directory -Path $codex -Force | Out-Null
    $config = Join-Path $codex 'config.toml'
    [System.IO.File]::WriteAllText($config, "model = `"keep-me`"`n")
    $configBefore = Get-FileHash -LiteralPath $config

    # Defect: the Codex target fails to install, or touches ~/.claude.
    $r = Invoke-Child $h $Installer -InstallCodex 'only'
    Check ($r.Code -eq 0) 'codex-only install exits 0'
    if ($r.Code -ne 0) { $r.Out | Write-Host }
    Check (-not (Test-Path -LiteralPath (Join-Path $h '.claude'))) 'codex-only install creates nothing under ~/.claude'
    $guards = @('dangerous-command-guard', 'bash-sensitive-read-guard', 'shell-env-secret-guard', 'merge-gate-guard')
    $missing = @($guards | Where-Object { -not (Test-Path -LiteralPath (Join-Path $codex 'hooks' 'guards' "$_.ps1")) })
    Check ((Test-Path -LiteralPath (Join-Path $codex 'hooks' 'pre-tool-use.ps1')) -and $missing.Count -eq 0) 'entry and the four guards are installed'
    # Defect: the installer writes the user's config.toml.
    Check ((Get-FileHash -LiteralPath $config).Hash -eq $configBefore.Hash) 'config.toml is left byte for byte'
    # Defect: the install notes leave out the trust step.
    Check ($r.Out -match 'open /hooks') 'install output names the /hooks trust step'

    # Defect: the registered command does not start the installed entry.
    $cmd = (Get-Content -LiteralPath (Join-Path $codex 'hooks.json') -Raw | ConvertFrom-Json).hooks.PreToolUse[0].hooks[0].command
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = 'git clean -fd' }; cwd = $RootDir } | ConvertTo-Json -Compress
    $errFile = Join-Path $scratch 'err'
    if ($IsWindows) {
        # As Codex starts it: cmd.exe /C "<command>", the line passed raw.
        $inFile = Join-Path $scratch 'in'
        [System.IO.File]::WriteAllText($inFile, $payload)
        $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/d /c `"$cmd`"" -RedirectStandardInput $inFile `
            -RedirectStandardOutput (Join-Path $scratch 'out') -RedirectStandardError $errFile -NoNewWindow -PassThru -Wait
        $code = $p.ExitCode
    } else {
        $payload | & sh -c $cmd 2> $errFile | Out-Null
        $code = $LASTEXITCODE
    }
    Check ($code -eq 2 -and ([System.IO.File]::ReadAllText($errFile)).Contains($AskNote)) 'the registered command runs the entry, which blocks an ask with the note'

    # Defect: verify fails a fresh install for want of trust, or says nothing about it.
    $r = Invoke-Child $h $Verifier @('-CodexOnly')
    Check ($r.Code -eq 0) 'verify.ps1 -CodexOnly passes a fresh install'
    Check ($r.Out -match 'TRUST: no Codex trust record') 'verify reports that no trust record exists'

    # Defect: verify passes when an installed guard differs from the repository.
    Add-Content -LiteralPath (Join-Path $codex 'hooks' 'guards' 'merge-gate-guard.ps1') -Value '# local edit'
    $r = Invoke-Child $h $Verifier @('-CodexOnly')
    Check ($r.Code -eq 1 -and $r.Out -match 'DIFF: codex hooks/guards/merge-gate-guard.ps1') 'verify fails on a changed guard and names it'

    Write-Host ''
    Write-Host '=== AGENTS.md (shared instructions, #1079) ==='
    Import-Module (Join-Path $RootDir 'scripts' 'lib' 'InstallPrompts.psm1') -Force -DisableNameChecking
    $agentsEnglish = Join-Path $scratch 'agents-english.md'
    Invoke-PolicyTemplate -Source (Join-Path $RootDir 'core' 'instructions' 'global.md.tmpl') -Destination $agentsEnglish -ContentLanguage 'english'
    $codexAgents = Join-Path $codex 'AGENTS.md'
    # Defect: Codex gets no global instructions; it reads no import and no
    # file outside its home, so the text has to be copied there.
    Check ((Test-Path -LiteralPath $codexAgents) -and (Get-CodexText $codexAgents) -ceq (Get-CodexText $agentsEnglish)) 'codex-only install writes ~/.codex/AGENTS.md, the shared text for the policy'
    # Since #1083 a Codex-only install builds on the shared tree, as every
    # tool selection does ("install the shared tree once and each chosen
    # tool's adapter on top of it"); before, it wrote nothing under ~/.agents.
    # Defect: Codex gets no shared skills or rules on a machine without Claude Code.
    Check ((Get-CodexText (Join-Path $h '.agents' 'instructions.md')) -ceq (Get-CodexText $agentsEnglish) -and (Test-Path -LiteralPath (Join-Path $h '.agents' 'skills' 'ci-fix' 'SKILL.md'))) 'codex-only install writes the shared tree to ~/.agents'
    # Defect: verify passes while AGENTS.md is not the shared text.
    Add-Content -LiteralPath $codexAgents -Value 'local note'
    $r = Invoke-Child $h $Verifier @('-CodexOnly')
    Check ($r.Code -eq 1 -and $r.Out -match 'DIFF: codex AGENTS.md') 'verify fails on a changed AGENTS.md and names it'
    # Defect: a reinstall overwrites an AGENTS.md edited after the install.
    $edited = Get-CodexText $codexAgents
    $r = Invoke-Child $h $Installer -InstallCodex 'only'
    Check ((Get-CodexText $codexAgents) -ceq $edited -and (Get-CodexText (Join-Path $codex 'AGENTS.md.claude-config')) -ceq (Get-CodexText $agentsEnglish) -and $r.Out -match 'Codex AGENTS.md kept') 'an edited AGENTS.md is kept, and the shared text goes beside it'
    $r = Invoke-Child $h $Verifier @('-CodexOnly')
    Check ($r.Code -eq 1 -and $r.Out -match 'AGENTS.md.claude-config, which Codex does not read') 'verify fails while the shared text is only beside AGENTS.md'
    # Defect: an AGENTS.md the user wrote before any install is overwritten.
    $h4 = New-Home 'own-agents'
    New-Item -ItemType Directory -Path (Join-Path $h4 '.codex') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $h4 '.codex' 'AGENTS.md'), "# My Codex rules`n")
    $null = Invoke-Child $h4 $Installer -InstallCodex 'only'
    Check ([System.IO.File]::ReadAllText((Join-Path $h4 '.codex' 'AGENTS.md')) -ceq "# My Codex rules`n") 'an AGENTS.md the installer did not write is kept'

    Write-Host ''
    Write-Host '=== hooks.json ownership ==='
    # Defect: the installer overwrites a hooks.json the user wrote.
    $h3 = New-Home 'own'
    $codex3 = Join-Path $h3 '.codex'
    New-Item -ItemType Directory -Path $codex3 -Force | Out-Null
    $userHooks = '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"my-hook"}]}]}}'
    [System.IO.File]::WriteAllText((Join-Path $codex3 'hooks.json'), $userHooks)
    $r = Invoke-Child $h3 $Installer -InstallCodex 'only'
    Check ([System.IO.File]::ReadAllText((Join-Path $codex3 'hooks.json')) -ceq $userHooks) 'a hooks.json the installer did not write is kept'
    Check ((Test-Path -LiteralPath (Join-Path $codex3 'hooks.json.claude-config')) -and $r.Out -match 'To merge it') 'the registration is written beside it, with merge steps'
    # Defect: verify passes while Codex reads no registration of the guards.
    $r = Invoke-Child $h3 $Verifier @('-CodexOnly')
    Check ($r.Code -eq 1 -and $r.Out -match 'not registered in hooks.json') 'verify fails while the registration is only beside hooks.json'

    Write-Host ''
    Write-Host "=== existing files: none, this installer's, the user's, the user's edit ==="
    # The four files of ~/.codex that a user or Codex may also write, placed by
    # the same rule (#1078): written when missing, replaced only when it is the
    # unedited file of an earlier install, else kept with the new text beside
    # it as <name>.claude-config.
    . (Join-Path $RootDir 'scripts' 'lib' 'codex-target.ps1')
    $owned = @('config.toml', 'rules/default.rules', 'AGENTS.md', 'hooks.json')
    function Get-Expected {
        param([string]$CodexDir, [string]$Name)
        switch ($Name) {
            'config.toml' { return Get-CodexText (Join-Path $RootDir 'adapters' 'codex' 'config' 'config.windows.toml') }
            'rules/default.rules' { return Get-CodexText (Join-Path $RootDir 'adapters' 'codex' 'rules' 'default.rules') }
            'AGENTS.md' { return Get-CodexText $agentsEnglish }
            'hooks.json' { return ((New-CodexTargetHooksJson -EntryPath (Join-Path $CodexDir 'hooks' 'pre-tool-use.ps1')) + "`n").Replace("`r`n", "`n") }
        }
    }
    $hn = New-Home 'owned-none'
    $cn = Join-Path $hn '.codex'
    $null = Invoke-Child $hn $Installer -InstallCodex 'only'
    foreach ($f in $owned) {
        # Defect: a file the target needs is not written on a machine without one.
        Check ((Get-CodexText (Join-Path $cn $f)) -ceq (Get-Expected $cn $f) -and -not (Test-Path -LiteralPath (Join-Path $cn "$f.claude-config"))) "none: $f is written"
    }
    # Defect: verify does not count the new files, or fails a fresh install.
    $r = Invoke-Child $hn $Verifier @('-CodexOnly')
    Check ($r.Code -eq 0 -and $r.Out -match 'SYNC: codex config.toml' -and $r.Out -match 'SYNC: codex rules/default.rules') 'none: verify passes and counts config.toml and the rules'
    $null = Invoke-Child $hn $Installer -InstallCodex 'only'
    foreach ($f in $owned) {
        # Defect: a reinstall takes its own unedited file for the user's.
        Check ((Get-CodexText (Join-Path $cn $f)) -ceq (Get-Expected $cn $f) -and -not (Test-Path -LiteralPath (Join-Path $cn "$f.claude-config"))) "this installer's: $f stays, nothing beside it"
    }
    $hu = New-Home 'owned-user'
    $cu = Join-Path $hu '.codex'
    New-Item -ItemType Directory -Path (Join-Path $cu 'rules') -Force | Out-Null
    foreach ($f in $owned) { [System.IO.File]::WriteAllText((Join-Path $cu $f), "user file $f`n") }
    $r = Invoke-Child $hu $Installer -InstallCodex 'only'
    foreach ($f in $owned) {
        # Defect: the installer overwrites a file the user wrote before any install.
        Check ([System.IO.File]::ReadAllText((Join-Path $cu $f)) -ceq "user file $f`n" -and (Get-CodexText (Join-Path $cu "$f.claude-config")) -ceq (Get-Expected $cu $f)) "the user's: $f is kept, the new text is beside it"
    }
    Check ($r.Out -match 'Codex config.toml kept' -and $r.Out -match 'Codex rules/default.rules kept') "the user's: the output names the kept config.toml and rules"
    # Defect: verify fails on the user's own config.toml, or passes while Codex
    # loads none of the rules.
    $r = Invoke-Child $hu $Verifier @('-CodexOnly')
    Check ($r.Code -eq 1 -and $r.Out -match 'INFO: codex config.toml \(template\) -- config.toml is kept as yours' -and $r.Out -match 'default.rules.claude-config, which Codex does not load') "the user's: verify reports config.toml without counting it, and fails on the rules"
    # The user's edit, the way Codex itself makes one.
    Add-Content -LiteralPath (Join-Path $cn 'config.toml') -Value "[hooks.state.`"x:pre_tool_use:0:0`"]`ntrusted_hash = `"x`""
    Add-Content -LiteralPath (Join-Path $cn 'rules' 'default.rules') -Value 'prefix_rule(pattern = ["ls"], decision = "allow")'
    Add-Content -LiteralPath (Join-Path $cn 'AGENTS.md') -Value 'local edit'
    Add-Content -LiteralPath (Join-Path $cn 'hooks.json') -Value ''
    $edited = @{}
    foreach ($f in $owned) { $edited[$f] = [System.IO.File]::ReadAllText((Join-Path $cn $f)) }
    $null = Invoke-Child $hn $Installer -InstallCodex 'only'
    foreach ($f in $owned) {
        # Defect: a reinstall overwrites a file edited after the install.
        Check ([System.IO.File]::ReadAllText((Join-Path $cn $f)) -ceq $edited[$f] -and (Get-CodexText (Join-Path $cn "$f.claude-config")) -ceq (Get-Expected $cn $f)) "the user's edit: $f is kept, the new text is beside it"
    }
    # Defect: verify fails once Codex has recorded trust or added an allowed
    # command, although the shipped rules are all there.
    $r = Invoke-Child $hn $Verifier @('-CodexOnly')
    Check ($r.Out -match 'INFO: codex config.toml \(template\)' -and $r.Out -notmatch 'DIFF: codex config.toml') "the user's edit: verify takes a config.toml with a trust record as not counted"
    Check ($r.Out -match 'SYNC: codex rules/default.rules') "the user's edit: verify finds the shipped rules in an appended default.rules"
    # Defect: the uninstall deletes the config.toml Codex recorded trust in,
    # or leaves the unedited template and rules behind.
    $hr = New-Home 'owned-remove'
    $null = Invoke-Child $hr $Installer -InstallCodex 'only'
    $r = Invoke-Child $hr $Installer @('-Uninstall', 'codex')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $hr '.codex' 'config.toml')) -and -not (Test-Path -LiteralPath (Join-Path $hr '.codex' 'rules' 'default.rules'))) 'uninstall removes the unedited config.toml and rules'
    $null = Invoke-Child $hn $Installer @('-Uninstall', 'codex')
    Check ([System.IO.File]::ReadAllText((Join-Path $cn 'config.toml')) -ceq $edited['config.toml']) 'uninstall keeps the edited config.toml'

    Write-Host ''
    Write-Host '=== Claude-only install ==='
    # Defect: the target is on when Codex is not found on the machine, or its
    # presence changes what a Claude-only install writes under ~/.claude. Inputs: "1" = global only,
    # "n" = no npm packages.
    $ha = New-Home 'claude-a'
    $hb = New-Home 'claude-b'
    $r = Invoke-Child $ha $Installer -Stdin "1`nn`n"
    Check ($r.Code -eq 0) 'Claude-only install exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $ha '.codex'))) 'a Claude-only install creates no ~/.codex'
    $r = Invoke-Child $hb $Installer -InstallCodex 'y' -Stdin "1`nn`n"
    Check ($r.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $hb '.codex' 'hooks.json'))) 'INSTALL_CODEX=y adds the Codex target'
    Check ((Get-TreeDigest (Join-Path $ha '.claude')) -ceq (Get-TreeDigest (Join-Path $hb '.claude'))) 'INSTALL_CODEX=y leaves the ~/.claude tree byte for byte as a Claude-only install'
    # Defect (#1080): with the Codex target, Codex finds none of the shared
    # skills where it reads them, gets one that directs Claude Code features,
    # or gets a hidden skill without the policy that keeps Codex from starting
    # it by itself.
    $hbSkills = Join-Path $hb '.agents' 'skills'
    Check ((Get-TreeDigest (Join-Path $RootDir 'core' 'skills' 'ci-fix')) -ceq (Get-TreeDigest (Join-Path $hbSkills 'ci-fix'))) 'with INSTALL_CODEX=y, ~/.agents/skills/ holds the global shared skills'
    Check (-not (Test-Path -LiteralPath (Join-Path $hbSkills 'harness')) -and -not (Test-Path -LiteralPath (Join-Path $hbSkills 'git-status'))) 'with INSTALL_CODEX=y, ~/.agents/skills/ holds no Claude-only or project skill'
    # Defect (#1102): the Claude Code part of a split skill reaches the Codex
    # copy, or the shared files of it do not.
    Check ((Get-TreeDigest (Join-Path $RootDir 'core' 'skills' 'pr-work')) -ceq (Get-TreeDigest (Join-Path $hbSkills 'pr-work'))) 'with INSTALL_CODEX=y, a split skill reaches ~/.agents/skills/ without its Claude Code part'
    Check (@([System.IO.File]::ReadAllLines((Join-Path $hbSkills 'ci-fix' 'agents' 'openai.yaml')) | Where-Object { $_ -ceq '  allow_implicit_invocation: false' }).Count -eq 1) 'with INSTALL_CODEX=y, a hidden shared skill has allow_implicit_invocation: false'

    Write-Host ''
    Write-Host '=== Shared instructions (#1079) ==='
    # Defect: the global install does not write the file ~/.claude/CLAUDE.md
    # imports, or the import is gone, so Claude Code loses the shared rules.
    $haShared = Join-Path $ha '.agents' 'instructions.md'
    Check ((Test-Path -LiteralPath $haShared) -and (Get-CodexText $haShared) -ceq (Get-CodexText $agentsEnglish)) 'a Claude-only install writes ~/.agents/instructions.md, the shared text for the policy'
    Check (@([System.IO.File]::ReadAllLines((Join-Path $ha '.claude' 'CLAUDE.md')) | Where-Object { $_.TrimEnd("`r") -ceq '@~/.agents/instructions.md' }).Count -eq 1) '~/.claude/CLAUDE.md imports it'
    # Defect: the Codex copy and the file Claude Code imports differ in one install.
    Check ((Get-CodexText (Join-Path $hb '.codex' 'AGENTS.md')) -ceq (Get-CodexText (Join-Path $hb '.agents' 'instructions.md'))) 'with INSTALL_CODEX=y, ~/.codex/AGENTS.md equals ~/.agents/instructions.md'

    # Project install (type 2). Defect: the project gets no AGENTS.md, or the
    # installer overwrites a CLAUDE.md the user wrote, or keeps it without
    # saying that Claude Code then reads none of the shared project rules.
    $agentsProject = Join-Path $scratch 'agents-project.md'
    Invoke-PolicyTemplate -Source (Join-Path $RootDir 'core' 'instructions' 'project.md.tmpl') -Destination $agentsProject -ContentLanguage 'english'
    $env:CREATE_LOCAL = 'n'
    $pa = Join-Path $scratch 'proj-a'
    New-Item -ItemType Directory -Path $pa -Force | Out-Null
    $r = Invoke-Child $ha $Installer -Stdin "2`n$pa`n"
    Check ($r.Code -eq 0 -and (Get-CodexText (Join-Path $pa 'AGENTS.md')) -ceq (Get-CodexText $agentsProject)) 'a project install writes AGENTS.md, the shared project rules for the policy'
    Check ($r.Out -notmatch 'does not import AGENTS.md') 'no import warning for the template CLAUDE.md'
    $pb = Join-Path $scratch 'proj-own'
    New-Item -ItemType Directory -Path $pb -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $pb 'CLAUDE.md'), "# My project`n")
    $r = Invoke-Child $ha $Installer -Stdin "2`n$pb`nk`n"
    Check ([System.IO.File]::ReadAllText((Join-Path $pb 'CLAUDE.md')) -ceq "# My project`n") 'a CLAUDE.md the user wrote is kept'
    Check ($r.Out -match 'Add this line to .*CLAUDE.md: @AGENTS.md') 'the install says to add the import line'
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
