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
foreach ($name in 'HOME', 'USERPROFILE', 'PATH', 'CODEX_HOME', 'INSTALL_CODEX', 'AGENT_LANGUAGE', 'CONTENT_LANGUAGE') {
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
    $env:PATH = "$fakeBin$([System.IO.Path]::PathSeparator)$($saved['PATH'])"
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
    Write-Host '=== Claude-only install ==='
    # Defect: the target is on by default, or its presence changes what a
    # Claude-only install writes under ~/.claude. Inputs: "1" = global only,
    # "n" = no npm packages.
    $ha = New-Home 'claude-a'
    $hb = New-Home 'claude-b'
    $r = Invoke-Child $ha $Installer -Stdin "1`nn`n"
    Check ($r.Code -eq 0) 'Claude-only install exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $ha '.codex'))) 'a Claude-only install creates no ~/.codex'
    $r = Invoke-Child $hb $Installer -InstallCodex 'y' -Stdin "1`nn`n"
    Check ($r.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $hb '.codex' 'hooks.json'))) 'INSTALL_CODEX=y adds the Codex target'
    Check ((Get-TreeDigest (Join-Path $ha '.claude')) -ceq (Get-TreeDigest (Join-Path $hb '.claude'))) 'INSTALL_CODEX=y leaves the ~/.claude tree byte for byte as a Claude-only install'
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
