#!/usr/bin/env pwsh
#Requires -Version 7.0
<#
.SYNOPSIS
    The tool selection of scripts/install.ps1 and scripts/verify.ps1 (#1083).
.DESCRIPTION
    PowerShell counterpart of tests/scripts/test-install-tools.sh, in scratch
    HOMEs: the shared tree in ~/.agents is installed once and each chosen
    tool's adapter on top of it, verify reports per tool, and one tool can be
    uninstalled without touching ~/.agents or the other tool. PATH holds no
    directory with a real claude or codex, so "found on this machine" means
    the fake commands a case puts in front. Each case names the defect it
    catches.
    Run: pwsh -NoProfile -File tests/scripts/test-install-tools.ps1
#>

$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Installer = Join-Path $RootDir 'scripts' 'install.ps1'
$Verifier = Join-Path $RootDir 'scripts' 'verify.ps1'

$script:Passed = 0
$script:Failed = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL: $Label" -ForegroundColor Red }
    return $Condition
}

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "install-tools-ps1-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$pwshPath = (Get-Process -Id $PID).Path
$sep = [System.IO.Path]::PathSeparator
$saved = @{}
foreach ($name in 'HOME', 'USERPROFILE', 'PATH', 'CODEX_HOME', 'INSTALL_CODEX', 'INSTALL_TOOLS', 'UNINSTALL_TOOL', 'AGENT_LANGUAGE', 'CONTENT_LANGUAGE', 'CREATE_LOCAL') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}

# Invoke-Child <home> <script> <args> [-Stdin]: runs a script in a child pwsh
# whose home is <home>; returns @{ Code; Out }.
function Invoke-Child {
    param([string]$Home_, [string]$Script, [string[]]$ScriptArgs = @(), [string]$Stdin = '')
    $env:HOME = $Home_
    $env:USERPROFILE = $Home_
    try {
        $out = $Stdin | & $pwshPath -NoProfile -File $Script @ScriptArgs 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $out }
    } finally {
        foreach ($name in 'HOME', 'USERPROFILE') { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
}

function New-Home {
    param([string]$Name)
    $h = Join-Path $scratch "$Name home"
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

# Every file below <dir> with its hash, sorted; top-level names in -Exclude
# and the caches pwsh and python keep in HOME are left out.
function Get-TreeDigest {
    param([string]$Dir, [string[]]$Exclude = @())
    if (-not (Test-Path -LiteralPath $Dir)) { return '' }
    $root = (Resolve-Path -LiteralPath $Dir).Path.TrimEnd('/', '\')
    $skip = @($Exclude + @('.local', 'Library', '.cache', 'AppData'))
    return (Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1) -replace '\\', '/'
        if (($rel -split '/')[0] -notin $skip) { "$rel $((Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash)" }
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

try {
    $claudeBin = Join-Path $scratch 'claude-bin'
    $codexBin = Join-Path $scratch 'codex-bin'
    New-FakeCommand $claudeBin 'claude'
    New-FakeCommand $claudeBin 'npm'
    New-FakeCommand $codexBin 'codex'
    $sysPath = @($saved['PATH'] -split [regex]::Escape([string]$sep) | Where-Object {
        $_ -and -not (Get-ChildItem -LiteralPath $_ -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -in 'codex', 'claude' })
    }) -join $sep
    $env:PATH = "$claudeBin$sep$sysPath"
    foreach ($name in 'CODEX_HOME', 'INSTALL_CODEX', 'INSTALL_TOOLS', 'UNINSTALL_TOOL') {
        Remove-Item "Env:$name" -ErrorAction SilentlyContinue
    }
    $env:AGENT_LANGUAGE = 'english'
    $env:CONTENT_LANGUAGE = 'english'
    $env:CREATE_LOCAL = 'n'

    Write-Host '=== Tool list and detection (InstallPrompts.psm1) ==='
    Import-Module (Join-Path $RootDir 'scripts' 'lib' 'InstallPrompts.psm1') -Force -DisableNameChecking
    # Defect: a list in another order or case installs the adapters in another
    # order, or twice; a misspelt tool installs nothing and says nothing.
    $null = Check ((ConvertTo-InstallToolList ' Codex,claude,codex') -ceq 'claude,codex') 'a list in any order and case comes out claude,codex, each once'
    $refused = $false
    try { $null = ConvertTo-InstallToolList 'claude,gemini' } catch { $refused = $true }
    $null = Check $refused 'an unknown tool is refused'
    # Defect: the default is not "the tools found", or not Claude Code when
    # none is found; a tool installed before is dropped. Run in a child pwsh,
    # whose $HOME is the scratch home.
    $probe = Join-Path $scratch 'probe.ps1'
    [System.IO.File]::WriteAllText($probe, "Import-Module '$(Join-Path $RootDir 'scripts' 'lib' 'InstallPrompts.psm1')' -DisableNameChecking`nWrite-Output ""TOOLS=`$(Find-InstallTools)""`n")
    $hd = New-Home 'detect'
    $env:PATH = $sysPath
    $null = Check ((Invoke-Child $hd $probe).Out -match 'TOOLS=claude\b') 'nothing found: claude'
    $env:PATH = "$codexBin$sep$sysPath"
    $null = Check ((Invoke-Child $hd $probe).Out -match 'TOOLS=codex\b') 'only codex on PATH: codex'
    $env:PATH = "$claudeBin$sep$codexBin$sep$sysPath"
    $null = Check ((Invoke-Child $hd $probe).Out -match 'TOOLS=claude,codex\b') 'both on PATH: claude,codex'
    New-Item -ItemType Directory -Path (Join-Path $hd '.codex') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $hd '.codex' '.install-manifest.json'), '{}')
    $env:PATH = "$claudeBin$sep$sysPath"
    $null = Check ((Invoke-Child $hd $probe).Out -match 'TOOLS=claude,codex\b') 'a codex installed before counts as found'
    # Defect: the legacy names stop working, or win over -Tools.
    $null = Check ((Resolve-InstallTools -Legacy 'y').Tools -ceq 'claude,codex') 'INSTALL_CODEX=y is claude,codex'
    $null = Check ((Resolve-InstallTools -Legacy 'only').Tools -ceq 'codex') 'INSTALL_CODEX=only is codex'
    $null = Check ((Resolve-InstallTools -Explicit 'claude' -Legacy 'only').Tools -ceq 'claude') '-Tools wins over INSTALL_CODEX'
    $env:PATH = "$claudeBin$sep$sysPath"

    Write-Host ''
    Write-Host '=== -Tools claude on a clean HOME (acceptance 1) ==='
    # Inputs: "1" = global only, "n" = no npm packages.
    $ha = New-Home 'claude'
    $r = Invoke-Child $ha $Installer @('-Tools', 'claude') -Stdin "1`nn`n"
    if (-not (Check ($r.Code -eq 0) '-Tools claude installs (exit 0)')) { $r.Out | Write-Host }
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $ha '.codex'))) '-Tools claude writes no ~/.codex'
    $null = Check (Test-Path -LiteralPath (Join-Path $ha '.agents' 'instructions.md')) '-Tools claude writes the shared tree'
    $r = Invoke-Child $ha $Verifier
    # verify.ps1 compares the Windows settings profile; off Windows the
    # deployed settings.json differs from it in permissions, before #1083 too.
    $diffs = @($r.Out -split "`n" | Where-Object { $_ -match 'DIFF:|MISS:' })
    $expected = if ($IsWindows) { $diffs.Count -eq 0 -and $r.Code -eq 0 } else { @($diffs | Where-Object { $_ -notmatch 'DIFF: settings\.json' }).Count -eq 0 }
    if (-not (Check $expected 'verify passes the install')) { $diffs | Write-Host }
    # Defect: verify does not report the shared tree and the adapter apart.
    $null = Check ($r.Out -match 'Shared tree \(~/\.agents\): \d+ checks, in sync: \d+, different: 0, missing: 0' -and $r.Out -match 'Claude Code \(~/\.claude\): \d+ checks') 'verify reports the shared tree and Claude Code on their own lines'
    $null = Check ($r.Out -notmatch 'Codex CLI \(') 'verify of a Claude-only install has no Codex line'

    Write-Host ''
    Write-Host '=== -Tools claude,codex writes nothing more outside ~/.codex and ~/.agents (acceptance 2) ==='
    $hb = New-Home 'both'
    $r = Invoke-Child $hb $Installer @('-Tools', 'claude,codex') -Stdin "1`nn`n"
    if (-not (Check ($r.Code -eq 0) '-Tools claude,codex installs (exit 0)')) { $r.Out | Write-Host }
    # Defect: the Codex adapter writes where a Claude-only install does not.
    $null = Check ((Get-TreeDigest $ha @('.agents', '.codex')) -ceq (Get-TreeDigest $hb @('.agents', '.codex'))) 'outside ~/.codex and ~/.agents the file list and contents equal a Claude-only install'
    $null = Check ((Get-TreeDigest (Join-Path $ha '.agents')) -ceq (Get-TreeDigest (Join-Path $hb '.agents'))) '~/.agents is the same for both selections'
    $toml = @(Get-ChildItem -LiteralPath (Join-Path $RootDir 'adapters' 'codex' 'agents') -Filter '*.toml' -File)
    $null = Check ($toml.Count -gt 0 -and @($toml | Where-Object { -not (Test-Path -LiteralPath (Join-Path $hb '.codex' 'agents' $_.Name)) }).Count -eq 0) 'the Codex agent roles are installed'
    $r = Invoke-Child $hb $Verifier @('-Tools', 'codex')
    $null = Check ($r.Code -eq 0 -and $r.Out -match 'Codex CLI \(.*\): \d+ checks, in sync: \d+, different: 0, missing: 0' -and $r.Out -notmatch 'Claude Code \(') 'verify -Tools codex checks the shared tree and Codex only, and passes'

    Write-Host ''
    Write-Host '=== Edited files under ~/.agents (acceptance 3) ==='
    $agents = Join-Path $ha '.agents'
    $rule = (Get-ChildItem -LiteralPath (Join-Path $agents 'rules') -Recurse -File -Filter '*.md' | Sort-Object FullName | Select-Object -First 1)
    $ruleRel = $rule.FullName.Substring($agents.Length + 1) -replace '\\', '/'
    Add-Content -LiteralPath $rule.FullName -Value 'my note'
    $edited = [System.IO.File]::ReadAllText($rule.FullName)
    # The divergence prompt reads "k" (keep), as a user at the console would.
    $r = Invoke-Child $ha $Installer @('-Tools', 'claude') -Stdin "1`nk`nn`n"
    # Defect: a reinstall overwrites a file the user edited, or keeps it silently.
    $null = Check ([System.IO.File]::ReadAllText($rule.FullName) -ceq $edited) 'a reinstall keeps the edited file'
    $null = Check ($r.Out -match 'kept 1 locally edited file' -and $r.Out.Contains("~/.agents/$ruleRel")) 'the reinstall reports it by name'
    $r = Invoke-Child $ha $Verifier @('-Tools', 'codex')
    $null = Check ($r.Code -eq 1 -and $r.Out.Contains("DIFF: ~/.agents/$ruleRel")) 'verify reports the edited file as a difference of the shared tree'
    Copy-Item -LiteralPath (Join-Path $RootDir 'core' $ruleRel) -Destination $rule.FullName -Force

    # Defect: a Codex-only run prunes or re-renders what the Claude Code
    # install wrote under ~/.agents.
    $hc = New-Home 'policy'
    $env:CONTENT_LANGUAGE = 'exclusive_bilingual'
    $null = Invoke-Child $hc $Installer @('-Tools', 'claude') -Stdin "1`nn`n"
    $before = Get-TreeDigest (Join-Path $hc '.agents')
    Remove-Item Env:CONTENT_LANGUAGE
    $r = Invoke-Child $hc $Installer @('-Tools', 'codex')
    $null = Check ($r.Code -eq 0 -and (Get-TreeDigest (Join-Path $hc '.agents')) -ceq $before) 'a Codex-only run after a Claude Code install leaves ~/.agents byte for byte'
    $env:CONTENT_LANGUAGE = 'english'

    Write-Host ''
    Write-Host '=== Uninstall one tool (acceptance 4) ==='
    $hd = New-Home 'uninstall-codex'
    $null = Invoke-Child $hd $Installer @('-Tools', 'claude,codex') -Stdin "1`nn`n"
    $agentsBefore = Get-TreeDigest (Join-Path $hd '.agents')
    $claudeBefore = Get-TreeDigest (Join-Path $hd '.claude')
    Add-Content -LiteralPath (Join-Path $hd '.codex' 'agents' 'analyst.toml') -Value '# mine'
    $r = Invoke-Child $hd $Installer @('-Uninstall', 'codex')
    if (-not (Check ($r.Code -eq 0) '-Uninstall codex exits 0')) { $r.Out | Write-Host }
    # Defect: the uninstall leaves the adapter's files, or deletes an edited one.
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $hd '.codex' 'hooks')) -and -not (Test-Path -LiteralPath (Join-Path $hd '.codex' 'hooks.json')) -and -not (Test-Path -LiteralPath (Join-Path $hd '.codex' 'AGENTS.md'))) "the Codex adapter's files are gone"
    $null = Check ((Get-Content -Raw -LiteralPath (Join-Path $hd '.codex' 'agents' 'analyst.toml')) -match '# mine' -and $r.Out -match 'Kept \(edited since the install\): agents/analyst.toml') 'an edited Codex file is kept and reported'
    # Defect: removing one tool removes the shared tree or the other tool.
    $null = Check ((Get-TreeDigest (Join-Path $hd '.agents')) -ceq $agentsBefore) '~/.agents is untouched'
    $null = Check ((Get-TreeDigest (Join-Path $hd '.claude')) -ceq $claudeBefore) '~/.claude is untouched'

    $he = New-Home 'uninstall-claude'
    $null = Invoke-Child $he $Installer @('-Tools', 'claude,codex') -Stdin "1`nn`n"
    $agentsBefore = Get-TreeDigest (Join-Path $he '.agents')
    $codexBefore = Get-TreeDigest (Join-Path $he '.codex')
    $env:UNINSTALL_TOOL = 'claude'
    $r = Invoke-Child $he $Installer
    Remove-Item Env:UNINSTALL_TOOL
    if (-not (Check ($r.Code -eq 0) 'UNINSTALL_TOOL=claude exits 0')) { $r.Out | Write-Host }
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $he '.claude' 'CLAUDE.md')) -and -not (Test-Path -LiteralPath (Join-Path $he '.claude' 'hooks')) -and -not (Test-Path -LiteralPath (Join-Path $he '.claude' '.install-manifest.json'))) "the Claude Code adapter's files are gone"
    # Defect: settings.json stays and registers hooks that no longer exist.
    $null = Check (-not (Test-Path -LiteralPath (Join-Path $he '.claude' 'settings.json')) -and (Test-Path -LiteralPath (Join-Path $he '.claude' 'settings.json.uninstalled'))) 'settings.json is moved aside, not deleted'
    $null = Check ((Get-TreeDigest (Join-Path $he '.agents')) -ceq $agentsBefore) '~/.agents is untouched'
    $null = Check ((Get-TreeDigest (Join-Path $he '.codex')) -ceq $codexBefore) '~/.codex is untouched'
    $r = Invoke-Child $he $Verifier
    $null = Check ($r.Code -eq 0 -and $r.Out -match 'Tools: codex') 'verify (tools found: codex) still passes'

    Write-Host ''
    Write-Host '=== Default selection ==='
    # Defect: without -Tools the installer ignores the tools found, or a
    # Codex-only machine gets a Claude Code install it did not ask for.
    $hf = New-Home 'found-codex'
    $env:PATH = "$codexBin$sep$sysPath"
    $r = Invoke-Child $hf $Installer
    $null = Check ($r.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $hf '.codex' 'hooks.json')) -and (Test-Path -LiteralPath (Join-Path $hf '.agents' 'instructions.md')) -and -not (Test-Path -LiteralPath (Join-Path $hf '.claude')) -and $r.Out -match 'Tools: codex \(found on this machine') 'only Codex found: the shared tree and the Codex adapter, no ~/.claude'
    $env:PATH = "$claudeBin$sep$sysPath"
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
