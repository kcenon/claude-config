# install-manifest.ps1
# PowerShell counterpart of scripts/install-manifest.sh.
# Provides Invoke-GuardedCopy for preserving local customizations across
# re-installs of bootstrap.ps1.
#
# Usage (dot-source):
#   . "$InstallDir/scripts/install-manifest.ps1"
#   Invoke-GuardedCopy -Src $src -Dest $dest -Key $key
#
# Environment:
#   MANIFEST_PATH    override manifest location
#   BOOTSTRAP_FORCE  "1" bypasses the divergence prompt and overwrites

$script:ManifestSchema = 1
$script:ManifestManagedKeys = @()

function Get-ManifestPath {
    if ($env:MANIFEST_PATH) { return $env:MANIFEST_PATH }
    return (Join-Path $HOME '.claude' '.install-manifest.json')
}

function Get-FileSha256 {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLower()
}

function Get-FileSha256LfNormalized {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $content = [System.IO.File]::ReadAllText($Path)
    $normalized = $content -replace "`r", ''
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($normalized)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return (($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '')
    }
    finally {
        $sha.Dispose()
    }
}

function Test-ManifestWindowsPlatform {
    $isWindowsVariable = Get-Variable -Name IsWindows -Scope Global -ErrorAction SilentlyContinue
    if ($isWindowsVariable) { return [bool]$isWindowsVariable.Value }
    return ($env:OS -eq 'Windows_NT')
}

function Reset-ManifestManagedKeys {
    $script:ManifestManagedKeys = @()
}

function Add-ManifestManagedKey {
    param([Parameter(Mandatory)][string]$Key)
    if (-not [string]::IsNullOrWhiteSpace($Key)) {
        $script:ManifestManagedKeys += $Key
    }
}

function Read-ManifestEntry {
    param([Parameter(Mandatory)][string]$Key)
    $files = Get-ManifestFiles
    if ($files.ContainsKey($Key)) { return [string]$files[$Key] }
    return ''
}

function Get-ManifestFiles {
    $manifestPath = Get-ManifestPath
    $files = @{}
    $manifest = $null
    if (Test-Path -LiteralPath $manifestPath) {
        try {
            $manifest = Get-Content -LiteralPath $manifestPath -Raw |
                ConvertFrom-Json -ErrorAction Stop
        }
        catch { $manifest = $null }
    }

    if ($manifest -and $manifest.files) {
        foreach ($prop in $manifest.files.PSObject.Properties) {
            $files[$prop.Name] = [string]$prop.Value
        }
    }
    return $files
}

function Write-ManifestFiles {
    param([Parameter(Mandatory)][hashtable]$Files)

    $manifestPath = Get-ManifestPath
    $dir = Split-Path -Parent $manifestPath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $orderedFiles = [ordered]@{}
    foreach ($key in ($Files.Keys | Sort-Object)) {
        $orderedFiles[$key] = [string]$Files[$key]
    }

    $out = [ordered]@{
        schema = $script:ManifestSchema
        files  = $orderedFiles
    }
    $out | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath -Encoding utf8
}

function Write-ManifestEntry {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Sha
    )
    $files = Get-ManifestFiles
    $files[$Key] = $Sha
    Write-ManifestFiles -Files $files
}

function Join-ManagedManifestPath {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Key
    )

    if ([System.IO.Path]::IsPathRooted($Key)) { return $null }

    $rootFull = [System.IO.Path]::GetFullPath($Root)
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $rootFull $Key))
    $comparison = if (Test-ManifestWindowsPlatform) {
        [System.StringComparison]::OrdinalIgnoreCase
    } else {
        [System.StringComparison]::Ordinal
    }

    if ([string]::Equals($candidate, $rootFull, $comparison)) { return $candidate }

    $rootPrefix = $rootFull.TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    ) + [System.IO.Path]::DirectorySeparatorChar

    if ($candidate.StartsWith($rootPrefix, $comparison)) { return $candidate }
    return $null
}

function Remove-EmptyManagedParents {
    <#
    .SYNOPSIS
    Removes the directories above a pruned path while they are empty. Stops at
    the first directory that still holds anything and never removes the root.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Path
    )

    $comparison = if (Test-ManifestWindowsPlatform) {
        [System.StringComparison]::OrdinalIgnoreCase
    } else {
        [System.StringComparison]::Ordinal
    }
    $rootPrefix = [System.IO.Path]::GetFullPath($Root).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    ) + [System.IO.Path]::DirectorySeparatorChar

    $dir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))
    while ($dir -and $dir.StartsWith($rootPrefix, $comparison)) {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { break }
        if (@(Get-ChildItem -LiteralPath $dir -Force).Count -gt 0) { break }
        try {
            Remove-Item -LiteralPath $dir -Force -ErrorAction Stop
        } catch {
            break
        }
        Write-Host "Manifest prune: removed empty directory: $($dir.Substring($rootPrefix.Length) -replace '\\', '/')"
        $dir = Split-Path -Parent $dir
    }
}

function Invoke-ManifestPrune {
    <#
    .SYNOPSIS
    Removes obsolete managed files when they are unchanged from the previous
    manifest entry, preserving locally edited files.
    .OUTPUTS
    PSCustomObject with Deleted, Preserved, Missing, Unsafe, and RemovedEntries.
    #>
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string[]]$ManagedKeys
    )

    if (-not $ManagedKeys -or $ManagedKeys.Count -eq 0) {
        Write-Host 'Manifest prune: skipped; no current managed files'
        return [pscustomobject]@{ Deleted = 0; Preserved = 0; Missing = 0; Unsafe = 0; RemovedEntries = 0 }
    }

    $manifestPath = Get-ManifestPath
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        return [pscustomobject]@{ Deleted = 0; Preserved = 0; Missing = 0; Unsafe = 0; RemovedEntries = 0 }
    }

    $files = Get-ManifestFiles
    if ($files.Count -eq 0) {
        return [pscustomobject]@{ Deleted = 0; Preserved = 0; Missing = 0; Unsafe = 0; RemovedEntries = 0 }
    }

    $comparison = if (Test-ManifestWindowsPlatform) {
        [System.StringComparer]::OrdinalIgnoreCase
    } else {
        [System.StringComparer]::Ordinal
    }
    $managed = [System.Collections.Generic.HashSet[string]]::new($comparison)
    foreach ($key in $ManagedKeys) {
        if (-not [string]::IsNullOrWhiteSpace($key)) { [void]$managed.Add($key) }
    }

    $deleted = 0
    $preserved = 0
    $missing = 0
    $unsafe = 0
    $removedEntries = 0
    $changed = $false

    foreach ($key in @($files.Keys | Sort-Object)) {
        if ($managed.Contains($key)) { continue }

        $path = Join-ManagedManifestPath -Root $Root -Key $key
        if (-not $path) {
            Write-Host "Manifest prune: skipped unsafe obsolete path: $key"
            $unsafe++
            continue
        }

        if (-not (Test-Path -LiteralPath $path)) {
            Write-Host "Manifest prune: removed stale manifest entry for missing file: $key"
            Remove-EmptyManagedParents -Root $Root -Path $path
            $files.Remove($key)
            $missing++
            $removedEntries++
            $changed = $true
            continue
        }

        $currentSha = Get-FileSha256 -Path $path
        $storedSha = [string]$files[$key]
        if ($currentSha -and $storedSha -and ($currentSha -eq $storedSha)) {
            Remove-Item -LiteralPath $path -Force
            Write-Host "Manifest prune: deleted obsolete managed file: $key"
            Remove-EmptyManagedParents -Root $Root -Path $path
            $files.Remove($key)
            $deleted++
            $removedEntries++
            $changed = $true
        } else {
            Write-Host "Manifest prune: preserved locally modified obsolete file: $key"
            $preserved++
        }
    }

    if ($changed) { Write-ManifestFiles -Files $files }

    return [pscustomobject]@{
        Deleted        = $deleted
        Preserved      = $preserved
        Missing        = $missing
        Unsafe         = $unsafe
        RemovedEntries = $removedEntries
    }
}

function Invoke-ManifestPruneTracked {
    param([Parameter(Mandatory)][string]$Root)
    return Invoke-ManifestPrune -Root $Root -ManagedKeys $script:ManifestManagedKeys
}

function Get-ManifestEditedKeys {
    <#
    .SYNOPSIS
    The keys of the manifest whose file exists and differs from the stored
    hash: a file the user edited after the install, which a reinstall keeps
    (#1083). Mirrors manifest_edited_keys.
    #>
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$Root)
    $files = Get-ManifestFiles
    $edited = @()
    foreach ($key in @($files.Keys | Sort-Object)) {
        $path = Join-ManagedManifestPath -Root $Root -Key $key
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ((Get-FileSha256 -Path $path) -ne [string]$files[$key]) { $edited += $key }
    }
    return , $edited
}

function Invoke-ManifestRemoveTracked {
    <#
    .SYNOPSIS
    Uninstall (#1083): deletes every file the manifest tracks under Root that
    still matches its stored hash, with the directories this leaves empty
    (never Root itself). A file edited since the install is kept and stays in
    the manifest; the manifest is deleted when it tracks nothing more.
    Mirrors manifest_remove_tracked.
    .OUTPUTS
    PSCustomObject with Removed and Kept.
    #>
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$Root)
    $manifestPath = Get-ManifestPath
    $removed = 0
    $kept = 0
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        return [pscustomobject]@{ Removed = 0; Kept = 0 }
    }
    $files = Get-ManifestFiles
    foreach ($key in @($files.Keys | Sort-Object)) {
        $path = Join-ManagedManifestPath -Root $Root -Key $key
        if (-not $path) {
            Write-Host "  Kept (path outside the install root): $key"
            $kept++
            continue
        }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $files.Remove($key)
            continue
        }
        if ((Get-FileSha256 -Path $path) -ne [string]$files[$key]) {
            Write-Host "  Kept (edited since the install): $key"
            $kept++
            continue
        }
        Remove-Item -LiteralPath $path -Force
        $files.Remove($key)
        $removed++
        Write-Host "  Removed: $key"
        Remove-EmptyManagedParents -Root $Root -Path $path | Out-Null
    }
    if ($files.Count -gt 0) {
        Write-ManifestFiles -Files $files
    } else {
        Remove-Item -LiteralPath $manifestPath -Force
    }
    Write-Host "  $removed file(s) removed, $kept kept"
    return [pscustomobject]@{ Removed = $removed; Kept = $kept }
}

function Invoke-ManifestTrackedCopy {
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Src,
        [Parameter(Mandatory)][string]$Dest,
        [Parameter(Mandatory)][string]$Key
    )

    if (-not (Test-Path -LiteralPath $Src -PathType Leaf)) { return $true }
    $destDir = Split-Path -Parent $Dest
    if ($destDir -and -not (Test-Path -LiteralPath $destDir -PathType Container)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    $result = Invoke-GuardedCopy -Src $Src -Dest $Dest -Key $Key
    Add-ManifestManagedKey -Key $Key
    return $result
}

function Copy-ManifestFiles {
    param(
        [Parameter(Mandatory)][string]$SourceDir,
        [Parameter(Mandatory)][string]$DestinationDir,
        [Parameter(Mandatory)][AllowEmptyString()][string]$KeyPrefix,
        [Parameter(Mandatory)][string[]]$Filters
    )

    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) { return }
    if (-not (Test-Path -LiteralPath $DestinationDir -PathType Container)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    foreach ($filter in $Filters) {
        Get-ChildItem -LiteralPath $SourceDir -Filter $filter -File -ErrorAction SilentlyContinue | ForEach-Object {
            $key = if ([string]::IsNullOrEmpty($KeyPrefix)) {
                $_.Name
            } else {
                (($KeyPrefix, $_.Name) -join '/') -replace '\\', '/'
            }
            $null = Invoke-ManifestTrackedCopy -Src $_.FullName -Dest (Join-Path $DestinationDir $_.Name) -Key $key
        }
    }
}

function Copy-ManifestTree {
    param(
        [Parameter(Mandatory)][string]$SourceDir,
        [Parameter(Mandatory)][string]$DestinationDir,
        [Parameter(Mandatory)][AllowEmptyString()][string]$KeyPrefix
    )

    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) { return }
    if (-not (Test-Path -LiteralPath $DestinationDir -PathType Container)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    $sourceRoot = [System.IO.Path]::GetFullPath($SourceDir).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    Get-ChildItem -LiteralPath $SourceDir -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $full = [System.IO.Path]::GetFullPath($_.FullName)
        $rel = $full.Substring($sourceRoot.Length).TrimStart(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
        $relKey = $rel -replace '\\', '/'
        $key = if ([string]::IsNullOrEmpty($KeyPrefix)) {
            $relKey
        } else {
            (($KeyPrefix, $relKey) -join '/') -replace '\\', '/'
        }
        $dest = Join-Path $DestinationDir $rel
        $null = Invoke-ManifestTrackedCopy -Src $_.FullName -Dest $dest -Key $key
    }
}

function Add-RetiredManagedManifestEntries {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][hashtable]$Entries
    )

    foreach ($key in ($Entries.Keys | Sort-Object)) {
        if (Read-ManifestEntry -Key $key) { continue }

        $path = Join-ManagedManifestPath -Root $Root -Key $key
        if (-not $path) {
            Write-Host "Manifest prune: skipped unsafe retired path: $key"
            continue
        }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }

        $currentSha = Get-FileSha256 -Path $path
        $currentLfSha = Get-FileSha256LfNormalized -Path $path
        $retiredSha = [string]$Entries[$key]
        if ($currentSha -and ($currentSha -eq $retiredSha)) {
            Write-ManifestEntry -Key $key -Sha $retiredSha
            Write-Host "Manifest prune: matched retired managed file: $key"
        } elseif ($currentSha -and $currentLfSha -and ($currentLfSha -eq $retiredSha)) {
            Write-ManifestEntry -Key $key -Sha $currentSha
            Write-Host "Manifest prune: matched retired managed file: $key"
        } else {
            Write-Host "Manifest prune: preserved locally edited retired file: $key"
        }
    }
}

function Invoke-GuardedCopy {
    <#
    .SYNOPSIS
    Copies Src to Dest with manifest-based preservation of local edits.
    .OUTPUTS
    System.Boolean. $true when the file was copied (or no change was
    needed), $false when the local file was kept by user choice.
    #>
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Src,
        [Parameter(Mandatory)][string]$Dest,
        [Parameter(Mandatory)][string]$Key
    )

    if (-not (Test-Path -LiteralPath $Src)) { return $true }

    # Fresh install for this destination.
    if (-not (Test-Path -LiteralPath $Dest)) {
        Copy-Item -LiteralPath $Src -Destination $Dest -Force
        $sha = Get-FileSha256 -Path $Src
        if ($sha) { Write-ManifestEntry -Key $Key -Sha $sha }
        return $true
    }

    $srcSha    = Get-FileSha256 -Path $Src
    $destSha   = Get-FileSha256 -Path $Dest
    $storedSha = Read-ManifestEntry -Key $Key

    # Nothing to copy. Record the source hash whenever the stored one differs:
    # a file brought in line with the source by hand otherwise keeps an older
    # stored hash, and the next upstream change reports a local edit that does
    # not exist (#974).
    if ($srcSha -and ($srcSha -eq $destSha)) {
        if ($storedSha -ne $srcSha) { Write-ManifestEntry -Key $Key -Sha $srcSha }
        return $true
    }

    if ($storedSha -and ($destSha -eq $storedSha)) {
        Copy-Item -LiteralPath $Src -Destination $Dest -Force
        Write-ManifestEntry -Key $Key -Sha $srcSha
        return $true
    }

    # Divergence: destination differs from both source and stored hash.
    if ($env:BOOTSTRAP_FORCE -eq '1') {
        Copy-Item -LiteralPath $Src -Destination $Dest -Force
        Write-ManifestEntry -Key $Key -Sha $srcSha
        return $true
    }

    Write-Host ''
    Write-Host "  Local changes detected in: $Dest"
    Write-Host '  Incoming version differs from both local and the last install.'
    $choice = Read-Host '  [k]eep local / [o]verwrite (default: keep)'
    if ([string]::IsNullOrEmpty($choice)) { $choice = 'k' }

    if ($choice -match '^[oO]$') {
        Copy-Item -LiteralPath $Src -Destination $Dest -Force
        Write-ManifestEntry -Key $Key -Sha $srcSha
        return $true
    }

    return $false
}

function Invoke-GuardedTemplateCopy {
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$SrcTmpl,
        [Parameter(Mandatory)][string]$Dest,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$DisplayLang
    )

    if (-not (Test-Path -LiteralPath $SrcTmpl)) { return $true }

    $tmpLang = Join-Path ([System.IO.Path]::GetTempPath()) "conversation-language_$([guid]::NewGuid()).md"
    $tmplContent = [System.IO.File]::ReadAllText($SrcTmpl)
    $rendered = $tmplContent -replace '\{\{AGENT_LANGUAGE_POLICY\}\}', $DisplayLang
    # Strip the developer-only tmpl-contract comment line so it does not leak into the rendered .md (issue #773, parity with #771).
    $rendered = (($rendered -split "`n") | Where-Object { $_ -notmatch 'tmpl-contract' }) -join "`n"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($tmpLang, $rendered, $utf8NoBom)
    
    $result = Invoke-GuardedCopy -Src $tmpLang -Dest $Dest -Key $Key
    
    Remove-Item -LiteralPath $tmpLang -Force -ErrorAction SilentlyContinue
    return $result
}

# Keys the repo profile owns unconditionally. A local value here never wins:
# `language` is chosen by the install-time policy prompt, and `permissions`
# (security) and `hooks` (the runtime guards settings.json points at) must not
# be able to survive an intentional repo change as a stale local block.
$script:SettingsPolicyKeys = @('language', 'permissions', 'hooks')

# Repo-defined keys that are nonetheless runtime state. `effortLevel` ships a
# default in both profiles but is written by the in-app /effort control, so a
# reinstall resetting it is the bug this list exists to prevent. Keep this list
# short: every entry is a key the repo can no longer change for existing
# installs. See docs/install.md, "Machine-local settings keys".
$script:SettingsRuntimeKeys = @('effortLevel')

# env keys the repo profile used to ship and has removed. Nothing reads them
# any more, so a live copy is dropped instead of being carried forward as
# machine-local, and the installer says so. `MAX_TEAMS` went with
# team-limit-guard in #969 (#974).
$script:SettingsRetiredEnvKeys = @('MAX_TEAMS')

function Merge-LocalSettingsKeys {
    <#
    .SYNOPSIS
    Carry machine-local top-level keys from the deployed settings.json into a
    staged copy of the repo profile.

    .DESCRIPTION
    settings.json is published by replacing the destination wholesale, which is
    deliberate -- the policy attributes have to be enforced on every install --
    but the blast radius was the whole file. Keys Claude Code writes itself
    (model, effortLevel, agentPushNotifEnabled, skipWorkflowUsageWarning) were
    reset by every reinstall with no warning (issue #915).

    Rules, in order:
      - $SettingsPolicyKeys      -> repo always wins
      - $SettingsRuntimeKeys     -> live always wins, even though the profile
                                    defines the key
      - any other key the profile defines -> repo wins
      - any key the profile does not define -> carried forward
      - env: merged one level, profile winning per key, so a machine-local
        variable survives without letting a stale value shadow the profile;
        $SettingsRetiredEnvKeys are dropped (Get-RetiredLocalSettingsKeys
        names them)

    Returns the names carried, so the caller can say what it preserved.
    #>
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$StagedPath,
        [Parameter(Mandatory)][string]$LivePath
    )

    if (-not (Test-Path -LiteralPath $LivePath -PathType Leaf)) { return @() }

    try {
        $staged = Get-Content -Raw -LiteralPath $StagedPath | ConvertFrom-Json
        $live = Get-Content -Raw -LiteralPath $LivePath | ConvertFrom-Json
    }
    catch {
        # An unparseable live file is not a reason to abort the install; the
        # publish that follows replaces it wholesale, which is the old behaviour.
        return @()
    }

    $profileKeys = @($staged.PSObject.Properties.Name)
    $carried = [System.Collections.Generic.List[string]]::new()

    foreach ($p in $live.PSObject.Properties) {
        if ($script:SettingsPolicyKeys -contains $p.Name) { continue }
        if ($p.Name -eq 'env') { continue }
        $known = $profileKeys -contains $p.Name
        if ($known -and ($script:SettingsRuntimeKeys -notcontains $p.Name)) { continue }
        if ($known) {
            $staged.$($p.Name) = $p.Value
        }
        else {
            $staged | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
        }
        $carried.Add($p.Name)
    }

    $liveEnv = $live.PSObject.Properties['env']
    if ($liveEnv -and $liveEnv.Value) {
        if (-not ($profileKeys -contains 'env')) {
            $staged | Add-Member -NotePropertyName 'env' -NotePropertyValue ([PSCustomObject]@{}) -Force
        }
        foreach ($e in $liveEnv.Value.PSObject.Properties) {
            if ($staged.env.PSObject.Properties.Name -contains $e.Name) { continue }
            if ($script:SettingsRetiredEnvKeys -contains $e.Name) { continue }
            $staged.env | Add-Member -NotePropertyName $e.Name -NotePropertyValue $e.Value -Force
            $carried.Add("env.$($e.Name)")
        }
    }

    if ($carried.Count -gt 0) {
        ($staged | ConvertTo-Json -Depth 32) | Set-Content -LiteralPath $StagedPath -Encoding UTF8
    }
    return $carried.ToArray()
}

function Get-RetiredLocalSettingsKeys {
    <#
    .SYNOPSIS
    Names the $SettingsRetiredEnvKeys entries that the deployed settings.json
    still holds and the staged profile does not define, as env.<key>: the keys
    Merge-LocalSettingsKeys drops. Mirrors retired_local_settings_keys.
    #>
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$StagedPath,
        [Parameter(Mandatory)][string]$LivePath
    )

    if (-not (Test-Path -LiteralPath $LivePath -PathType Leaf)) { return @() }

    try {
        $staged = Get-Content -Raw -LiteralPath $StagedPath | ConvertFrom-Json
        $live = Get-Content -Raw -LiteralPath $LivePath | ConvertFrom-Json
    }
    catch {
        return @()
    }

    $liveEnv = $live.PSObject.Properties['env']
    if (-not ($liveEnv -and $liveEnv.Value)) { return @() }
    $stagedEnv = $staged.PSObject.Properties['env']
    $profileEnvKeys = if ($stagedEnv -and $stagedEnv.Value) { @($stagedEnv.Value.PSObject.Properties.Name) } else { @() }

    $retired = [System.Collections.Generic.List[string]]::new()
    foreach ($e in $liveEnv.Value.PSObject.Properties) {
        if ($script:SettingsRetiredEnvKeys -notcontains $e.Name) { continue }
        if ($profileEnvKeys -contains $e.Name) { continue }
        $retired.Add("env.$($e.Name)")
    }
    return $retired.ToArray()
}

function Update-ClaudeSettingsJson {
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [Parameter(Mandatory)][string]$AgentLang,
        [Parameter(Mandatory)][string]$ContentLang
    )

    if (-not (Test-Path -LiteralPath $SettingsPath)) { return $true }

    try {
        $settingsObj = Get-Content -Raw -LiteralPath $SettingsPath | ConvertFrom-Json
        
        # Update agent language
        if ($settingsObj.PSObject.Properties.Name -contains 'language') {
            $settingsObj.language = $AgentLang
        } else {
            $settingsObj | Add-Member -NotePropertyName 'language' -NotePropertyValue $AgentLang -Force
        }

        if ($ContentLang -ne 'english') {
            if (-not ($settingsObj.PSObject.Properties.Name -contains 'env')) {
                $settingsObj | Add-Member -NotePropertyName 'env' -NotePropertyValue ([PSCustomObject]@{})
            }
            if (-not $settingsObj.env) {
                $settingsObj.env = [PSCustomObject]@{}
            }
            if ($settingsObj.env.PSObject.Properties.Name -contains 'CLAUDE_CONTENT_LANGUAGE') {
                $settingsObj.env.CLAUDE_CONTENT_LANGUAGE = $ContentLang
            } else {
                $settingsObj.env | Add-Member -NotePropertyName 'CLAUDE_CONTENT_LANGUAGE' -NotePropertyValue $ContentLang -Force
            }
        } else {
            # Idempotent reset for english policy
            if (($settingsObj.PSObject.Properties.Name -contains 'env') -and ($settingsObj.env)) {
                if ($settingsObj.env.PSObject.Properties.Name -contains 'CLAUDE_CONTENT_LANGUAGE') {
                    $settingsObj.env.PSObject.Properties.Remove('CLAUDE_CONTENT_LANGUAGE')
                    
                    # If env is now empty, remove it entirely to keep settings.json clean
                    if (@($settingsObj.env.PSObject.Properties).Count -eq 0) {
                        $settingsObj.PSObject.Properties.Remove('env')
                    }
                }
            }
        }

        ($settingsObj | ConvertTo-Json -Depth 32) | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
        return $true
    } catch {
        return $false
    }
}

# Guard ask mode (#1094), off unless asked for: ask (the default, nothing is
# written), resolve (env.CLAUDE_GUARD_ASK_MODE=resolve) or auto (resolve, and
# auto mode with the profile below). Parity with GUARD_ASK_MODES,
# GUARD_AUTO_MODE_SOFT_DENY, guard_ask_mode_of_settings and
# apply_guard_ask_mode in install-manifest.sh, which explain the profile.
$script:GuardAskModes = @('ask', 'resolve', 'auto')
$script:GuardAutoModeSoftDeny = @(
    '$defaults'
    'Guard Ask - Recursive Local Delete: a recursive rm of the current directory, a parent directory, a glob over one of them, .git, the repository top level, a path outside the repository, or an absolute path outside a session temp directory'
    'Guard Ask - Stash Discard: git stash drop or git stash clear, which discard stashed changes for good'
    'Guard Ask - Remote Ref Delete: git push --delete, git push -d or git push <remote> :<ref>, which delete a branch or a tag on the remote'
    'Guard Ask - GitHub Resource Delete: gh <group> delete, gh release delete-asset, or gh api -X DELETE, which delete a GitHub resource for good'
)

function Get-GuardAskModeOfSettings {
    <#
    .SYNOPSIS
    The guard ask mode a settings.json holds: auto, resolve or ask. A missing
    or unreadable file is ask. Mirrors guard_ask_mode_of_settings.
    #>
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'ask' }
    try { $s = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json } catch { return 'ask' }
    $envProp = $s.PSObject.Properties['env']
    $value = if ($envProp -and $envProp.Value) { $envProp.Value.PSObject.Properties['CLAUDE_GUARD_ASK_MODE'] } else { $null }
    if (-not $value -or $value.Value -cne 'resolve') { return 'ask' }
    $marker = $envProp.Value.PSObject.Properties['CLAUDE_GUARD_AUTO_PROFILE']
    if ($marker -and $marker.Value -ceq '1') { return 'auto' }
    return 'resolve'
}

function Set-GuardAskMode {
    <#
    .SYNOPSIS
    Writes a guard ask mode into a staged settings.json, after
    Merge-LocalSettingsKeys. ask removes env.CLAUDE_GUARD_ASK_MODE and
    env.CLAUDE_GUARD_AUTO_PROFILE and leaves the file untouched when it has
    neither. Throws on an unknown mode or a file
    that cannot be written. Mirrors apply_guard_ask_mode.
    #>
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [Parameter(Mandatory)][string]$Mode
    )
    if ($script:GuardAskModes -notcontains $Mode) {
        throw "the guard ask mode must be ask, resolve or auto, not $Mode"
    }
    if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { return }
    $s = Get-Content -Raw -LiteralPath $SettingsPath | ConvertFrom-Json
    $envProp = $s.PSObject.Properties['env']

    if ($Mode -eq 'ask') {
        if (-not ($envProp -and $envProp.Value -and ($envProp.Value.PSObject.Properties['CLAUDE_GUARD_ASK_MODE'] -or $envProp.Value.PSObject.Properties['CLAUDE_GUARD_AUTO_PROFILE']))) { return }
        $envProp.Value.PSObject.Properties.Remove('CLAUDE_GUARD_ASK_MODE')
        $envProp.Value.PSObject.Properties.Remove('CLAUDE_GUARD_AUTO_PROFILE')
        if (@($envProp.Value.PSObject.Properties).Count -eq 0) { $s.PSObject.Properties.Remove('env') }
    }
    else {
        if (-not ($envProp -and $envProp.Value)) {
            $s | Add-Member -NotePropertyName 'env' -NotePropertyValue ([PSCustomObject]@{}) -Force
        }
        $s.env | Add-Member -NotePropertyName 'CLAUDE_GUARD_ASK_MODE' -NotePropertyValue 'resolve' -Force
        $s.env.PSObject.Properties.Remove('CLAUDE_GUARD_AUTO_PROFILE')
        if ($Mode -eq 'auto') {
            $s.env | Add-Member -NotePropertyName 'CLAUDE_GUARD_AUTO_PROFILE' -NotePropertyValue '1' -Force
            if (-not $s.PSObject.Properties['permissions'] -or -not $s.permissions) {
                $s | Add-Member -NotePropertyName 'permissions' -NotePropertyValue ([PSCustomObject]@{}) -Force
            }
            $s.permissions.PSObject.Properties.Remove('disableAutoMode')
            $s.permissions | Add-Member -NotePropertyName 'defaultMode' -NotePropertyValue 'auto' -Force
            if (-not $s.PSObject.Properties['autoMode'] -or -not $s.autoMode) {
                $s | Add-Member -NotePropertyName 'autoMode' -NotePropertyValue ([PSCustomObject]@{}) -Force
            }
            $s.autoMode | Add-Member -NotePropertyName 'classifyAllShell' -NotePropertyValue $true -Force
            $rules = [System.Collections.Generic.List[string]]::new()
            if ($s.autoMode.PSObject.Properties['soft_deny']) {
                foreach ($r in @($s.autoMode.soft_deny)) { $rules.Add([string]$r) }
            }
            foreach ($r in $script:GuardAutoModeSoftDeny) {
                if (-not $rules.Contains($r)) { $rules.Add($r) }
            }
            $s.autoMode | Add-Member -NotePropertyName 'soft_deny' -NotePropertyValue $rules.ToArray() -Force
        }
    }
    ($s | ConvertTo-Json -Depth 32) | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
}

# Hook handlers that only do work where memory sync is set up (#1024),
# matched as substrings of the handler command so one list covers both
# profiles. On Windows the Edit|Write entry runs edit-guard-dispatcher.ps1,
# whose routing table holds memory-write-guard alone since #964;
# tests/scripts/test-install-memory-hooks.sh fails if it gains another guard.
# Parity with MEMORY_HOOK_COMMANDS in install-manifest.sh.
$script:MemoryHookCommands = @('memory-write-guard', 'memory-integrity-check', 'memory-access-logger', 'edit-guard-dispatcher')

function Test-MemorySyncConfigured {
    <#
    .SYNOPSIS
    True when <ClaudeDir>/memory-shared exists, or when CLAUDE_MEMORY_REPO_URL
    is set for this run. Mirrors memory_sync_configured.

    .PARAMETER ClaudeDir
    The .claude directory being installed or verified. Defaults to the one
    memory-write-guard.ps1 reads: $env:HOME, then $env:USERPROFILE.
    #>
    [OutputType([bool])]
    param([string]$ClaudeDir)

    if (-not $ClaudeDir) {
        $homeDir = if ($env:HOME) { $env:HOME } elseif ($env:USERPROFILE) { $env:USERPROFILE } else { [System.Environment]::GetFolderPath('UserProfile') }
        $ClaudeDir = Join-Path $homeDir '.claude'
    }
    $memoryShared = Join-Path $ClaudeDir 'memory-shared'
    if (Test-Path -LiteralPath $memoryShared -PathType Container) { return $true }
    return (-not [string]::IsNullOrEmpty($env:CLAUDE_MEMORY_REPO_URL))
}

function Remove-MemoryHooksUnlessSynced {
    <#
    .SYNOPSIS
    Without memory sync, removes the $MemoryHookCommands handlers from a staged
    settings.json, with any matcher entry or event they leave empty.

    .DESCRIPTION
    Each of those hooks exits early when ~/.claude/memory-shared is missing,
    but its process still starts, and the Edit|Write dispatcher starts pwsh on
    every Edit and Write. Returns the file names of the removed commands.
    Mirrors drop_memory_hooks_unless_synced. -ClaudeDir is passed on to
    Test-MemorySyncConfigured.
    #>
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [string]$ClaudeDir
    )

    if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { return @() }
    if (Test-MemorySyncConfigured -ClaudeDir $ClaudeDir) { return @() }

    try {
        $settings = Get-Content -Raw -LiteralPath $SettingsPath | ConvertFrom-Json
    }
    catch {
        return @()
    }

    $hooksProp = $settings.PSObject.Properties['hooks']
    if (-not ($hooksProp -and $hooksProp.Value)) { return @() }

    $removed = [System.Collections.Generic.List[string]]::new()
    foreach ($evt in @($hooksProp.Value.PSObject.Properties)) {
        $keptEntries = [System.Collections.Generic.List[object]]::new()
        foreach ($entry in @($evt.Value)) {
            $keptHandlers = [System.Collections.Generic.List[object]]::new()
            foreach ($handler in @($entry.hooks)) {
                $command = [string]$handler.command
                $isMemoryHook = $false
                foreach ($name in $script:MemoryHookCommands) {
                    if ($command.Contains($name)) { $isMemoryHook = $true; break }
                }
                if ($isMemoryHook) {
                    $removed.Add((($command -split ' ')[-1] -split '[/\\]')[-1])
                }
                else {
                    $keptHandlers.Add($handler)
                }
            }
            if ($keptHandlers.Count -gt 0) {
                $entry.hooks = $keptHandlers.ToArray()
                $keptEntries.Add($entry)
            }
        }
        if ($keptEntries.Count -gt 0) {
            $hooksProp.Value.$($evt.Name) = $keptEntries.ToArray()
        }
        else {
            $hooksProp.Value.PSObject.Properties.Remove($evt.Name)
        }
    }

    if ($removed.Count -gt 0) {
        ($settings | ConvertTo-Json -Depth 32) | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
    }
    return $removed.ToArray()
}
