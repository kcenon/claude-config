<#
.SYNOPSIS
    The guard ask mode of scripts/install.ps1 and scripts/verify.ps1 (#1094).
.DESCRIPTION
    Runs install.ps1 with INSTALL_GUARD_ASK_MODE against an isolated scratch
    HOME: nothing changes unless the mode is asked for, what resolve and auto
    write into ~/.claude/settings.json, that a reinstall keeps the installed
    mode and ask turns it off, that a user's own autoMode entries survive, and
    what verify.ps1 reports. Each case names the defect it catches. The bash
    twin is tests/scripts/test-install-guard-ask-mode.sh.
    Run: pwsh -NoProfile -File tests/scripts/test-install-guard-ask-mode.ps1
#>

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Installer = Join-Path $RootDir 'scripts' 'install.ps1'
$Verifier = Join-Path $RootDir 'scripts' 'verify.ps1'
$ProfilePath = Join-Path $RootDir 'global' 'settings.windows.json'

$script:Passed = 0
$script:Failed = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL: $Label" -ForegroundColor Red }
}

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "install-guard-ask-mode-ps1-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$pwshPath = (Get-Process -Id $PID).Path
$saved = @{}
foreach ($name in 'HOME', 'USERPROFILE', 'PATH', 'INSTALL_GUARD_ASK_MODE', 'AGENT_LANGUAGE', 'CONTENT_LANGUAGE', 'CREATE_LOCAL') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}

# Invoke-Child <home> <script> <mode, '' = unset> [args]: inputs "1" = global
# only, "n" = no npm packages.
function Invoke-Child {
    param([string]$Home_, [string]$Script, [string]$Mode = '', [string[]]$ScriptArgs = @())
    $env:HOME = $Home_
    $env:USERPROFILE = $Home_
    if ($Mode) { $env:INSTALL_GUARD_ASK_MODE = $Mode } else { Remove-Item Env:INSTALL_GUARD_ASK_MODE -ErrorAction SilentlyContinue }
    try {
        $out = "1`nn`n" | & $pwshPath -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $out }
    } finally {
        foreach ($name in 'HOME', 'USERPROFILE') { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Remove-Item Env:INSTALL_GUARD_ASK_MODE -ErrorAction SilentlyContinue
    }
}

function New-Home {
    param([string]$Name)
    $h = Join-Path $scratch $Name
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

function Get-Settings {
    param([string]$Home_)
    return (Get-Content -Raw -LiteralPath (Join-Path $Home_ '.claude' 'settings.json') | ConvertFrom-Json)
}

function Get-Canonical {
    param($Node)
    return ($Node | ConvertTo-Json -Depth 32 -Compress)
}

try {
    $fakeBin = Join-Path $scratch 'bin'
    New-Item -ItemType Directory -Path $fakeBin -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $fakeBin 'claude.cmd') -Value '@echo claude test'
        Set-Content -LiteralPath (Join-Path $fakeBin 'npm.cmd') -Value '@exit /b 0'
    } else {
        Set-Content -LiteralPath (Join-Path $fakeBin 'claude') -Value ("#!/bin/sh`necho claude test`n" -replace "`r", '')
        Set-Content -LiteralPath (Join-Path $fakeBin 'npm') -Value ("#!/bin/sh`nexit 0`n" -replace "`r", '')
        & chmod +x (Join-Path $fakeBin 'claude') (Join-Path $fakeBin 'npm')
    }
    $env:PATH = "$fakeBin$([System.IO.Path]::PathSeparator)$($saved['PATH'])"
    $env:AGENT_LANGUAGE = 'english'
    $env:CONTENT_LANGUAGE = 'english'
    $profileObj = Get-Content -Raw -LiteralPath $ProfilePath | ConvertFrom-Json
    $profilePermissions = Get-Canonical $profileObj.permissions

    Write-Host '=== default: no mode asked for ==='
    $ha = New-Home 'default'
    $hb = New-Home 'explicit-ask'
    $r = Invoke-Child $ha $Installer
    Check ($r.Code -eq 0) 'install without a mode exits 0'
    $null = Invoke-Child $hb $Installer 'ask'
    $s = Get-Settings $ha
    # Defect: the default install writes the switch or the auto mode profile.
    Check ((-not $s.env.PSObject.Properties['CLAUDE_GUARD_ASK_MODE']) -and (-not $s.PSObject.Properties['autoMode']) -and (Get-Canonical $s.permissions) -ceq $profilePermissions) 'no CLAUDE_GUARD_ASK_MODE, no autoMode, the profile''s permissions'
    # Defect: an explicit ask writes anything a default install does not.
    $fa = (Get-FileHash -LiteralPath (Join-Path $ha '.claude' 'settings.json')).Hash
    $fb = (Get-FileHash -LiteralPath (Join-Path $hb '.claude' 'settings.json')).Hash
    Check ($fa -eq $fb) 'INSTALL_GUARD_ASK_MODE=ask installs the same settings.json byte for byte'
    $r = Invoke-Child $ha $Verifier
    Check ($r.Out -match 'guard ask mode: ask') 'verify reports ask'

    Write-Host ''
    Write-Host '=== resolve ==='
    $hr = New-Home 'resolve'
    $r = Invoke-Child $hr $Installer 'resolve'
    $s = Get-Settings $hr
    # Defect: the switch is not written, or resolve also turns auto mode on.
    Check ($r.Code -eq 0 -and $s.env.CLAUDE_GUARD_ASK_MODE -ceq 'resolve' -and -not $s.env.PSObject.Properties['CLAUDE_GUARD_AUTO_PROFILE']) 'env.CLAUDE_GUARD_ASK_MODE is resolve, without the auto profile marker'
    Check ((Get-Canonical $s.permissions) -ceq $profilePermissions -and -not $s.PSObject.Properties['autoMode']) 'permissions stay the profile''s, no autoMode'
    $r = Invoke-Child $hr $Verifier
    Check ($r.Out -match 'guard ask mode: resolve') 'verify reports resolve'

    Write-Host ''
    Write-Host '=== auto ==='
    $hu = New-Home 'auto'
    New-Item -ItemType Directory -Path (Join-Path $hu '.claude') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $hu '.claude' 'settings.json'), '{"autoMode": {"environment": ["Source control: example.test/me"], "soft_deny": ["$defaults", "Never touch prod-db"]}}')
    $r = Invoke-Child $hu $Installer 'auto'
    $s = Get-Settings $hu
    Check ($r.Code -eq 0) 'install with INSTALL_GUARD_ASK_MODE=auto exits 0'
    # Defect: the profile does not turn auto mode on, or loosens bypass mode.
    Check ($s.permissions.defaultMode -ceq 'auto' -and -not $s.permissions.PSObject.Properties['disableAutoMode'] -and $s.permissions.disableBypassPermissionsMode -ceq 'disable') 'defaultMode auto, no disableAutoMode, bypass mode still disabled'
    # Defect: the entries cannot tell the profile is on, or a resolve install
    # defers to the classifier without the profile.
    Check ($s.env.CLAUDE_GUARD_ASK_MODE -ceq 'resolve' -and $s.env.CLAUDE_GUARD_AUTO_PROFILE -ceq '1') 'env.CLAUDE_GUARD_ASK_MODE is resolve and env.CLAUDE_GUARD_AUTO_PROFILE is 1'
    # Defect: narrow Bash allow rules still pass a command without the
    # classifier, or the built-in classifier rules are dropped.
    $soft = @($s.autoMode.soft_deny)
    Check ($s.autoMode.classifyAllShell -eq $true -and $soft -ccontains '$defaults') 'classifyAllShell is true and soft_deny keeps $defaults'
    Check (@($soft | Where-Object { $_.StartsWith('Guard Ask - ') }).Count -eq 4) 'the guard''s ask categories without a remedy are soft_deny rules'
    # Defect: the user's own entries are lost.
    Check (@($s.autoMode.environment) -ccontains 'Source control: example.test/me' -and $soft -ccontains 'Never touch prod-db') 'the user''s environment and soft_deny entries survive'
    # Defect: the profile drifts from the bash installer's.
    $bashSoft = $null
    if (-not $IsWindows -and (Get-Command bash -ErrorAction SilentlyContinue) -and (Get-Command jq -ErrorAction SilentlyContinue)) {
        $bashSoft = & bash -c '. "$1/scripts/install-manifest.sh" && printf "%s" "$GUARD_AUTO_MODE_SOFT_DENY" | jq -c .' _ $RootDir
        Check ($bashSoft -ceq (Get-Canonical @($soft | Where-Object { $_ -ceq '$defaults' -or $_.StartsWith('Guard Ask - ') }))) 'the soft_deny rules equal the bash installer''s'
    }
    $r = Invoke-Child $hu $Verifier
    Check ($r.Out -match 'guard ask mode: auto') 'verify reports auto'
    if ($IsWindows) { Check ($r.Out -match 'SYNC: settings.json') 'verify compares an auto install with the auto profile' }

    $before = (Get-FileHash -LiteralPath (Join-Path $hu '.claude' 'settings.json')).Hash
    $r = Invoke-Child $hu $Installer
    # Defect: a reinstall without the option drops the mode and leaves a half profile.
    Check ($r.Code -eq 0 -and (Get-FileHash -LiteralPath (Join-Path $hu '.claude' 'settings.json')).Hash -eq $before) 'a reinstall without the option keeps auto, byte for byte'

    $r = Invoke-Child $hu $Installer 'ask'
    $s = Get-Settings $hu
    # Defect: ask does not turn the mode off (the switch is carried over as a
    # machine-local env key) or auto mode stays on.
    Check ($r.Code -eq 0 -and -not $s.env.PSObject.Properties['CLAUDE_GUARD_ASK_MODE'] -and -not $s.env.PSObject.Properties['CLAUDE_GUARD_AUTO_PROFILE'] -and (Get-Canonical $s.permissions) -ceq $profilePermissions) 'INSTALL_GUARD_ASK_MODE=ask removes the switch and restores the profile''s permissions'

    Write-Host ''
    Write-Host '=== invalid value ==='
    $before = (Get-FileHash -LiteralPath (Join-Path $hr '.claude' 'settings.json')).Hash
    $r = Invoke-Child $hr $Installer 'yolo'
    # Defect: an unknown mode is accepted, or half written.
    Check ($r.Code -ne 0 -and $r.Out -match 'must be ask, resolve or auto' -and (Get-FileHash -LiteralPath (Join-Path $hr '.claude' 'settings.json')).Hash -eq $before) 'an unknown mode fails and leaves settings.json as it was'
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
