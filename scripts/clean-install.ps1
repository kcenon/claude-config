# clean-install.ps1
# Brings the machine back to a clean install of this repository (#1112),
# PowerShell counterpart of scripts/clean-install.sh: backs up and removes what
# the installer wrote for each coding agent (Claude Code in ~/.claude, Codex
# CLI in $env:CODEX_HOME or ~/.codex) and the shared tree in ~/.agents, then
# runs scripts/install.ps1 and scripts/verify.ps1.
#
# Usage:
#   scripts/clean-install.ps1 [-Tools claude,codex] [-Yes] [-DryRun]
#                             [-BackupDir DIR] [-ResetSettings]
#
#   -Tools LIST      the tools to install (claude, codex); passed to install.ps1.
#                    Without it, install.ps1 takes the tools found on the machine.
#   -Yes             do not ask before removing. install.ps1 still reads its
#                    answers (install type, npm, ...) from the input, which this
#                    script leaves to it.
#   -DryRun          print what would be backed up and removed; change nothing
#   -BackupDir DIR   the backup of this run; it must not exist or be empty.
#                    Default: ~/.agents/backups/clean-install-<timestamp>
#   -ResetSettings   remove ~/.claude/settings.json as well (after its backup),
#                    so your own keys (model, theme, ...) are not carried over
# The environment variables of install.ps1 (INSTALL_TOOLS, AGENT_LANGUAGE,
# CONTENT_LANGUAGE, INSTALL_GUARD_ASK_MODE, ...) reach it as well.
#
# What is removed, the path set and the exit status are as in
# clean-install.sh; see its header. A target counts as installed only when its
# install manifest exists, and one that is not installed again keeps the files
# at installer paths that its manifest does not track (#1120). The path set comes from install.ps1 run
# once into a scratch HOME (and CODEX_HOME) under the temp directory, with a
# stub claude command on PATH and the answers "1" (global only) and "n" (no
# npm packages), so the run writes nowhere else and downloads nothing.

#Requires -Version 7.0

param(
    [string]$Tools = '',
    [switch]$Yes,
    [switch]$DryRun,
    [string]$BackupDir = '',
    [switch]$ResetSettings
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = $PSScriptRoot
$Pwsh = (Get-Process -Id $PID).Path

function Stop-Run {
    param([string]$Message, [int]$Code = 1)
    [Console]::Error.WriteLine("clean-install: $Message")
    exit $Code
}

# Every check that can refuse the run comes before the first change.
if ($PSBoundParameters.ContainsKey('BackupDir') -and -not $BackupDir) { Stop-Run '-BackupDir needs a directory' 2 }
if ($env:UNINSTALL_TOOL) { Stop-Run 'UNINSTALL_TOOL is set, which makes install.ps1 uninstall; unset it' 2 }
if ($env:INSTALL_GUARD_ASK_MODE -and $env:INSTALL_GUARD_ASK_MODE -cnotin @('ask', 'resolve', 'auto')) {
    Stop-Run "the guard ask mode must be ask, resolve or auto, not '$env:INSTALL_GUARD_ASK_MODE'" 2
}

Import-Module (Join-Path $ScriptDir 'lib' 'InstallPrompts.psm1') -Force -DisableNameChecking
# The tools install.ps1 will install, by its own rule (#1083).
try {
    $choice = Resolve-InstallTools -Explicit $(if ($Tools) { $Tools } else { $env:INSTALL_TOOLS }) -Legacy $env:INSTALL_CODEX
} catch {
    Stop-Run "$_" 2
}
$installTools = $choice.Tools

$roots = [ordered]@{
    claude = Join-Path $HOME '.claude'
    codex  = $(if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' })
    agents = Join-Path $HOME '.agents'
}
$labels = @{ claude = 'Claude Code'; codex = 'Codex CLI'; agents = 'Shared tree' }

$work = Join-Path ([System.IO.Path]::GetTempPath()) "claude-clean-install-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null

# Invoke-PathProbe: runs install.ps1 into a scratch HOME; see the header.
function Invoke-PathProbe {
    $probeHome = Join-Path $work 'home'
    $probeBin = Join-Path $work 'bin'
    New-Item -ItemType Directory -Path $probeHome, $probeBin -Force | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $probeBin 'claude.cmd') -Value "@echo off`r`necho claude (clean-install path probe)`r`n"
    } else {
        $stub = Join-Path $probeBin 'claude'
        [System.IO.File]::WriteAllText($stub, "#!/bin/sh`necho 'claude (clean-install path probe)'`n")
        & chmod +x $stub
    }
    $set = @{
        HOME = $probeHome; USERPROFILE = $probeHome; CODEX_HOME = (Join-Path $probeHome '.codex')
        PATH = "$probeBin$([System.IO.Path]::PathSeparator)$env:PATH"
        AGENT_LANGUAGE = 'english'; CONTENT_LANGUAGE = 'english'; CREATE_LOCAL = 'n'
        INSTALL_TOOLS = $null; INSTALL_CODEX = $null; UNINSTALL_TOOL = $null; INSTALL_GUARD_ASK_MODE = $null
        PROJECT_DIR = $null; MANIFEST_PATH = $null; BOOTSTRAP_FORCE = $null
    }
    $saved = @{}
    foreach ($name in $set.Keys) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $set[$name])
    }
    Write-Host 'Finding the paths the installer writes (a test install into a scratch HOME)...'
    try {
        $log = "1`nn`n" | & $Pwsh -NoProfile -File (Join-Path $ScriptDir 'install.ps1') -Tools 'claude,codex' 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        foreach ($name in $set.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
    if ($code -ne 0) {
        ($log -split "`n" | Select-Object -Last 20) | ForEach-Object { [Console]::Error.WriteLine("    $_") }
        Stop-Run "the test install that finds the installer's paths failed (above); nothing was changed."
    }
    foreach ($t in 'claude', 'agents') {
        if (-not (Test-Path -LiteralPath (Join-Path $probeHome ".$t" '.install-manifest.json') -PathType Leaf)) {
            Stop-Run "the test install wrote no manifest, so the installer's paths are unknown; nothing was changed."
        }
    }
    return $probeHome
}

function Get-ManifestKeys {
    param([string]$Path)
    $doc = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
    if ($doc -isnot [System.Collections.IDictionary] -or $doc['files'] -isnot [System.Collections.IDictionary]) {
        throw 'no files object'
    }
    return @($doc['files'].Keys)
}

# Test-TargetPath <root> <name>: @{ Rel; Why }. Why is $null when nothing is
# there, '' for a plain file to remove, else the reason it is left alone.
function Test-TargetPath {
    param([string]$Root, [string]$Name)
    if ([string]::IsNullOrEmpty($Name) -or $Name -match "[`t`r`n]" -or [System.IO.Path]::IsPathRooted($Name)) {
        return @{ Rel = '-'; Why = "not a plain relative path: '$Name'" }
    }
    $parts = @($Name -split '[\\/]' | Where-Object { $_ -and $_ -ne '.' })
    if ($parts.Count -eq 0 -or $parts -contains '..') { return @{ Rel = '-'; Why = "outside the target: '$Name'" } }
    $rel = $parts -join '/'
    $path = Join-Path $Root $rel
    if (-not (Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue)) { return @{ Rel = $rel; Why = $null } }
    # A link below the root may lead out of it; such a path is left alone.
    $cur = $Root
    foreach ($part in $parts) {
        $cur = Join-Path $cur $part
        if ((Get-Item -LiteralPath $cur -Force).LinkType) { return @{ Rel = $rel; Why = 'a symbolic link in its path' } }
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @{ Rel = $rel; Why = 'not a file' } }
    return @{ Rel = $rel; Why = '' }
}

# Get-TargetList <target> <root> <probe root> <installed again>:
# @{ Found; Remove; Keep; Settings }. Only the manifest's keys, the probe's
# keys, <key>.claude-config beside each and the fixed names are looked at: no
# directory is listed, apart from the root's own entries for
# settings.json.uninstalled.
function Get-TargetList {
    param([string]$Target, [string]$Root, [string]$ProbeRoot, [bool]$Again)
    $manifest = Join-Path $Root '.install-manifest.json'
    $tracked = @()
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        try { $tracked = Get-ManifestKeys $manifest } catch {
            Stop-Run "the install manifest cannot be read: $manifest ($_); nothing was changed."
        }
    }
    $probeManifest = Join-Path $ProbeRoot '.install-manifest.json'
    $pathSet = if (Test-Path -LiteralPath $probeManifest -PathType Leaf) { Get-ManifestKeys $probeManifest } else { @() }
    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($n in @($tracked) + @($pathSet)) { $null = $names.Add($n) }
    foreach ($n in @($names)) { $null = $names.Add("$n.claude-config") }
    if ($Target -eq 'claude') {
        $null = $names.Add('.full-suite-active')
        if (Test-Path -LiteralPath $Root -PathType Container) {
            Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -cmatch '^settings\.json\.uninstalled(\.[0-9]{14})?$' } |
                ForEach-Object { $null = $names.Add($_.Name) }
        }
    }
    # Only the manifest says this repository installed the target: a tool keeps
    # its own settings at some of the installer's paths (#1120).
    $found = Test-Path -LiteralPath $manifest -PathType Leaf
    # A target installed again loses every file at an installer path, since the
    # installer's version takes its place. One that is not installed again keeps
    # a file there that the manifest does not track: nothing would replace it.
    $untracked = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    if (-not $Again) {
        foreach ($n in @($pathSet)) { $null = $untracked.Add($n) }
        foreach ($n in @($tracked)) { $null = $untracked.Remove($n) }
    }
    $remove = [System.Collections.Generic.List[string]]::new()
    $keep = [System.Collections.Generic.List[string]]::new()
    foreach ($n in ($names | Sort-Object -CaseSensitive -Culture '')) {
        $r = Test-TargetPath $Root $n
        if ($null -eq $r.Why) { continue }
        if ($r.Why) { $keep.Add("$($r.Rel)`t$($r.Why)") }
        elseif ($untracked.Contains($n)) { $keep.Add("$($r.Rel)`tnot installed by this repository, and the tool is not installed again") }
        else { $remove.Add($r.Rel) }
    }
    $settings = $false
    if ($Target -eq 'claude') {
        $r = Test-TargetPath $Root 'settings.json'
        if ($r.Why -eq '') { $settings = $true }
        elseif ($r.Why) { $keep.Add("settings.json`t$($r.Why), so it is not backed up") }
    }
    if ((Test-Path -LiteralPath $manifest -PathType Leaf) -and -not (Get-Item -LiteralPath $manifest -Force).LinkType) {
        $remove.Add('.install-manifest.json')
    }
    return @{ Found = $found; Remove = $remove; Keep = $keep; Settings = $settings }
}

try {
    $probeHome = Invoke-PathProbe

    # Which targets are cleaned, and the lists. Order: claude, codex, agents.
    $state = [ordered]@{}
    $removeList = [System.Collections.Generic.List[object]]::new()
    $backupList = [System.Collections.Generic.List[object]]::new()
    $keepList = [System.Collections.Generic.List[object]]::new()
    $settingsFile = $null
    $settingsDropped = $false
    foreach ($t in $roots.Keys) {
        $selected = if ($t -eq 'agents') { $true } else { Test-InstallTool $installTools $t }
        $list = Get-TargetList $t $roots[$t] (Join-Path $probeHome ".$t") $selected
        $cleaned = $list.Found -or $selected
        $state[$t] = @{ Found = $list.Found; Selected = $selected; Cleaned = $cleaned }
        if (-not $cleaned) { continue }
        foreach ($k in $list.Remove) { $removeList.Add(@($t, $k)) }
        foreach ($k in $list.Keep) { $keepList.Add(@($t, $k)) }
        if ($list.Settings) {
            $settingsFile = Join-Path $roots[$t] 'settings.json'
            # Claude Code cleaned but not installed again: settings.json would
            # register the hooks just removed, so it goes too (as
            # Uninstall-ClaudeGlobal moves it aside).
            if (-not $selected) { $settingsDropped = $true }
            if ($ResetSettings -or -not $selected) { $removeList.Add(@($t, 'settings.json')) } else { $backupList.Add(@($t, 'settings.json')) }
        }
    }
    foreach ($e in $removeList) { $backupList.Add($e) }

    # The backup directory, checked before anything is changed.
    if ($BackupDir) {
        $backup = [System.IO.Path]::GetFullPath($BackupDir, (Get-Location).Path)
        if ((Test-Path -LiteralPath $backup) -and (-not (Test-Path -LiteralPath $backup -PathType Container) -or
                @(Get-ChildItem -LiteralPath $backup -Force).Count -gt 0)) {
            Stop-Run "-BackupDir $backup exists and is not an empty directory; nothing was changed."
        }
    } else {
        $backup = Join-Path $roots['agents'] 'backups' "clean-install-$(Get-Date -Format yyyyMMdd-HHmmss)"
        if (Test-Path -LiteralPath $backup) { $backup = "$backup-$PID" }
    }

    Write-Host ''
    Write-Host 'Clean install'
    if ($choice.Source -eq 'detected') {
        Write-Host "  Tools to install: $installTools (found on this machine; choose with -Tools claude,codex)"
    } else {
        Write-Host "  Tools to install: $installTools"
    }
    foreach ($t in $roots.Keys) {
        $s = $state[$t]
        $what = if (-not $s.Cleaned) { 'nothing installed, left alone' }
            elseif ($s.Selected) { 'cleaned and installed again' }
            else { 'cleaned and NOT installed again (not in the tool selection)' }
        Write-Host ('  {0,-12} {1}  installed: {2}  -> {3}' -f $labels[$t], $roots[$t], $(if ($s.Found) { 'yes' } else { 'no' }), $what)
    }
    Write-Host ''
    Write-Host "Files to back up and remove ($($removeList.Count)):"
    foreach ($e in $removeList) { Write-Host "  $(Join-Path $roots[$e[0]] $e[1])" }
    if ($removeList.Count -eq 0) { Write-Host '  (none)' }
    if ($settingsDropped) {
        Write-Host ''
        Write-Host "$settingsFile is removed too: Claude Code is not installed again, and it registers the hooks removed above."
    } elseif ($settingsFile -and -not $ResetSettings) {
        Write-Host ''
        Write-Host 'Backed up and left for the installer, which carries your own keys over:'
        Write-Host "  $settingsFile (-ResetSettings removes it as well)"
    }
    if ($keepList.Count -gt 0) {
        Write-Host ''
        Write-Host 'Left in place:'
        foreach ($e in $keepList) {
            $rel, $why = $e[1] -split "`t", 2
            Write-Host "  $(Join-Path $roots[$e[0]] $rel) ($why)"
        }
    }
    foreach ($t in 'claude', 'codex') {
        if ($state[$t].Found -and -not $state[$t].Selected) {
            Write-Host ''
            Write-Host "WARNING: $($labels[$t]) is installed but not in the tool selection: the files this repository"
            Write-Host "  installed for it are removed and not installed again. Add $t to -Tools to keep it."
        }
    }
    Write-Host ''
    if ($backupList.Count -gt 0) { Write-Host "Backup directory: $backup" }
    $installArgs = @()
    if ($Tools) { $installArgs = @('-Tools', $Tools) }
    Write-Host "Then: $((@('scripts/install.ps1') + $installArgs) -join ' '), and scripts/verify.ps1"

    if ($DryRun) {
        Write-Host ''
        Write-Host 'Dry run: nothing was changed.'
        exit 0
    }

    if (-not $Yes) {
        if ([Console]::IsInputRedirected) {
            Stop-Run 'there is no terminal to ask on and -Yes was not given; nothing was changed.'
        }
        $answer = Read-Host 'Back up and remove these files, then install? [y/N]'
        if ($answer -cnotin @('y', 'Y', 'yes', 'YES')) { Stop-Run 'not confirmed; nothing was changed.' }
    }

    # Back up everything first; one failed copy stops the run before any removal.
    if ($backupList.Count -gt 0) {
        try {
            New-Item -ItemType Directory -Path $backup -Force | Out-Null
        } catch {
            Stop-Run "the backup directory $backup could not be created; nothing was removed."
        }
        foreach ($e in $backupList) {
            $src = Join-Path $roots[$e[0]] $e[1]
            $dst = Join-Path $backup $e[0] $e[1]
            try {
                New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
                Copy-Item -LiteralPath $src -Destination $dst -Force
                if ((Get-FileHash -Algorithm SHA256 -LiteralPath $src).Hash -ne (Get-FileHash -Algorithm SHA256 -LiteralPath $dst).Hash) {
                    throw 'the copy differs'
                }
            } catch {
                Stop-Run "the backup of $src failed ($($_.Exception.Message)); nothing was removed. The partial backup is in $backup."
            }
        }
        Write-Host "Backed up $($backupList.Count) file(s) to $backup"
    }

    # Remove, with the directories this leaves empty (never the target's root).
    $removed = 0
    foreach ($e in $removeList) {
        $root = $roots[$e[0]]
        $path = Join-Path $root $e[1]
        try {
            Remove-Item -LiteralPath $path -Force
        } catch {
            Stop-Run "$path could not be removed after $removed removal(s); the installer was not run. Every file is in $backup."
        }
        $removed++
        $rootFull = [System.IO.Path]::GetFullPath($root).TrimEnd('/', '\')
        $dir = [System.IO.Path]::GetFullPath((Split-Path -Parent $path))
        while ($dir.Length -gt $rootFull.Length -and $dir.StartsWith($rootFull)) {
            if (@(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue).Count -gt 0) { break }
            try { Remove-Item -LiteralPath $dir -Force } catch { break }
            $dir = Split-Path -Parent $dir
        }
    }
    Write-Host "Removed $removed file(s)."

    Write-Host ''
    Write-Host "Running $((@('scripts/install.ps1') + $installArgs) -join ' ')"
    & $Pwsh -NoProfile -File (Join-Path $ScriptDir 'install.ps1') @installArgs
    if ($LASTEXITCODE -ne 0) {
        if ($backupList.Count -gt 0) { [Console]::Error.WriteLine("The files removed are in $backup.") }
        Stop-Run "install.ps1 failed (exit $LASTEXITCODE)."
    }

    Write-Host ''
    Write-Host 'Running scripts/verify.ps1'
    & $Pwsh -NoProfile -File (Join-Path $ScriptDir 'verify.ps1')
    $rc = $LASTEXITCODE

    Write-Host ''
    if ($backupList.Count -gt 0) {
        Write-Host "Clean install done. The previous files are in $backup"
        Write-Host '  (claude/, codex/, agents/ hold paths relative to ~/.claude, the Codex home and ~/.agents).'
        Write-Host "  To put one back: Copy-Item `"$(Join-Path $backup 'claude' '<path>')`" `"$(Join-Path $roots['claude'] '<path>')`""
    } else {
        Write-Host 'Clean install done. There was nothing to back up.'
    }
    if (Test-InstallTool $installTools 'codex') {
        Write-Host 'Codex CLI: config.toml and hooks.json were written new, so trust the hook again: start codex,'
        Write-Host '  open /hooks and trust the PreToolUse hook.'
    }
    exit $rc
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
