# codex-target.ps1
# The Codex CLI target of scripts/install.ps1 and scripts/verify.ps1 (#1078),
# PowerShell counterpart of scripts/lib/codex-target.sh. Dot-sourced, not run.
# Off unless asked for: INSTALL_CODEX=y|only for install.ps1, -Codex or
# -CodexOnly for verify.ps1.
#
# What it installs, under $env:CODEX_HOME (default ~/.codex):
#   hooks/pre-tool-use.ps1  the Codex entry, from adapters/codex/hooks/
#   hooks/guards/*.ps1      the core guards, from core/guards/
#   hooks.json              the PreToolUse registration of the entry
#   AGENTS.md               the shared global instructions (#1079), rendered
#                           from core/instructions/global.md.tmpl
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude or .claude is read or written, and config.toml is
# never written. hooks.json is replaced only when it is the file a previous run
# wrote, unedited; otherwise the registration goes to hooks.json.claude-config
# beside it; AGENTS.md likewise, with AGENTS.md.claude-config beside it. The
# header of codex-target.sh says what verify can and cannot tell
# about the trust Codex records for the hook.

$script:CodexTargetEntry = 'pre-tool-use.ps1'
$script:CodexTargetTimeout = 30
$script:CodexTargetAside = 'hooks.json.claude-config'
$script:CodexTargetAgentsAside = 'AGENTS.md.claude-config'

function Get-CodexTargetHome {
    if ($env:CODEX_HOME) { return $env:CODEX_HOME }
    return (Join-Path $HOME '.codex')
}

function Write-CodexNote {
    param([string]$Message, [string]$Color = 'Blue')
    Write-Host "  $Message" -ForegroundColor $Color
}

# The hooks.json this target registers. Codex runs the command with cmd.exe /C
# on Windows and with the user's shell elsewhere; a double-quoted path works in
# both.
function New-CodexTargetHooksJson {
    param([Parameter(Mandatory)][string]$EntryPath)
    $doc = [ordered]@{
        description = 'claude-config Codex guards (adapters/codex, #1078). Written by scripts/install.ps1; a local edit is kept and the next version is written to hooks.json.claude-config.'
        hooks       = [ordered]@{
            PreToolUse = @(
                [ordered]@{
                    matcher = 'Bash'
                    hooks   = @(
                        [ordered]@{
                            type    = 'command'
                            command = "pwsh -NoProfile -File `"$EntryPath`""
                            timeout = $script:CodexTargetTimeout
                        }
                    )
                }
            )
        }
    }
    return ($doc | ConvertTo-Json -Depth 8)
}

# Install-CodexTarget -RepoDir <dir>
# Needs install-manifest.ps1 dot-sourced. Throws with a reason when it cannot
# install.
function Install-CodexTarget {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        # The content-language policy of the shared instructions in AGENTS.md;
        # $env:CONTENT_LANGUAGE, else english, when not given.
        [string]$ContentLanguage = $(if ($env:CONTENT_LANGUAGE) { $env:CONTENT_LANGUAGE } else { 'english' })
    )

    $codexHome = Get-CodexTargetHome
    $hooksDir = Join-Path $codexHome 'hooks'
    $entrySrc = Join-Path $RepoDir 'adapters' 'codex' 'hooks' $script:CodexTargetEntry
    $guardsSrc = Join-Path $RepoDir 'core' 'guards'
    if (-not (Test-Path -LiteralPath $entrySrc -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $guardsSrc 'dangerous-command-guard.ps1') -PathType Leaf)) {
        throw "Codex target: source missing ($entrySrc or core/guards/)"
    }

    $prevManifest = $env:MANIFEST_PATH
    $prevKeys = $script:ManifestManagedKeys
    $env:MANIFEST_PATH = Join-Path $codexHome '.install-manifest.json'
    Reset-ManifestManagedKeys
    try {
        New-Item -ItemType Directory -Path (Join-Path $hooksDir 'guards') -Force | Out-Null
        $null = Invoke-ManifestTrackedCopy -Src $entrySrc -Dest (Join-Path $hooksDir $script:CodexTargetEntry) -Key "hooks/$($script:CodexTargetEntry)"
        Copy-ManifestFiles -SourceDir $guardsSrc -DestinationDir (Join-Path $hooksDir 'guards') -KeyPrefix 'hooks/guards' -Filters @('*.ps1')

        $newJson = Join-Path ([System.IO.Path]::GetTempPath()) "claude-codex-hooks-$([guid]::NewGuid()).json"
        try {
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            [System.IO.File]::WriteAllText($newJson, (New-CodexTargetHooksJson -EntryPath (Join-Path $hooksDir $script:CodexTargetEntry)) + "`n", $utf8NoBom)
            $placed = Set-CodexTargetHooksJson -NewFile $newJson -CodexHome $codexHome
        } finally {
            Remove-Item -LiteralPath $newJson -Force -ErrorAction SilentlyContinue
        }
        $agentsPlaced = Install-CodexTargetAgentsMd -RepoDir $RepoDir -CodexHome $codexHome -ContentLanguage $ContentLanguage
        $null = Invoke-ManifestPruneTracked -Root $codexHome
    } finally {
        $env:MANIFEST_PATH = $prevManifest
        $script:ManifestManagedKeys = $prevKeys
    }

    Write-CodexNote "Codex guards installed in $hooksDir (entry, guards/)" 'Green'
    $changed = $false
    switch ($placed) {
        'new'     { Write-CodexNote "Codex hooks.json written: $(Join-Path $codexHome 'hooks.json')" 'Green' }
        'updated' { Write-CodexNote "Codex hooks.json updated: $(Join-Path $codexHome 'hooks.json')" 'Green'; $changed = $true }
        'current' { Write-CodexNote "Codex hooks.json already current: $(Join-Path $codexHome 'hooks.json')" }
        'aside' {
            Write-CodexNote 'Codex hooks.json kept: it was not written by this installer, or it was edited since.' 'Yellow'
            Write-CodexNote "  The registration was written to $(Join-Path $codexHome $script:CodexTargetAside) instead." 'Yellow'
            Write-Host "  To merge it, add the PreToolUse group of that file to the `"hooks`" object of"
            Write-Host "  $(Join-Path $codexHome 'hooks.json'), or register the same command under [hooks] in config.toml."
        }
    }
    $agentsMd = Join-Path $codexHome 'AGENTS.md'
    switch ($agentsPlaced.Placed) {
        { $_ -in 'new', 'updated' } { Write-CodexNote "Codex AGENTS.md written: $agentsMd (shared instructions, $($agentsPlaced.Size) bytes)" 'Green' }
        'current' { Write-CodexNote "Codex AGENTS.md already current: $agentsMd" }
        'aside' {
            Write-CodexNote 'Codex AGENTS.md kept: it was not written by this installer, or it was edited since.' 'Yellow'
            Write-CodexNote "  The shared instructions were written to $(Join-Path $codexHome $script:CodexTargetAgentsAside) instead." 'Yellow'
            Write-Host '  Codex reads only AGENTS.md: copy the parts you want from that file into it.'
        }
    }
    if ($agentsPlaced.Size -ge $script:SharedInstructionsCodexLimit) {
        Write-CodexNote "The shared instructions are $($agentsPlaced.Size) bytes; Codex reads at most $($script:SharedInstructionsCodexLimit) by default (project_doc_max_bytes)." 'Yellow'
    }
    Write-CodexTrustNotice -Changed $changed
}

# Renders the shared global instructions for the policy and places them as
# AGENTS.md. Returns @{ Placed; Size }.
function Install-CodexTargetAgentsMd {
    param([string]$RepoDir, [string]$CodexHome, [string]$ContentLanguage = 'english')
    . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
    $policy = $ContentLanguage
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "claude-codex-agents-$([guid]::NewGuid()).md"
    try {
        Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $policy
        $size = (Get-Item -LiteralPath $tmp).Length
        $placed = Set-CodexTargetOwnedFile -NewFile $tmp -CodexHome $CodexHome -Name 'AGENTS.md' -Aside $script:CodexTargetAgentsAside
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    return @{ Placed = $placed; Size = $size }
}

# Returns new, updated, current or aside.
function Set-CodexTargetHooksJson {
    param([string]$NewFile, [string]$CodexHome)
    return (Set-CodexTargetOwnedFile -NewFile $NewFile -CodexHome $CodexHome -Name 'hooks.json' -Aside $script:CodexTargetAside)
}

# Writes <Name> when it is missing or is the unedited file of an earlier run;
# otherwise writes <Aside> beside it. Returns new, updated, current or aside.
function Set-CodexTargetOwnedFile {
    param([string]$NewFile, [string]$CodexHome, [string]$Name, [string]$Aside)
    $dest = Join-Path $CodexHome $Name
    $newSha = Get-FileSha256 -Path $NewFile
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $Name -Sha $newSha
        Add-ManifestManagedKey -Key $Name
        return 'new'
    }
    $destSha = Get-FileSha256 -Path $dest
    $stored = Read-ManifestEntry -Key $Name
    if ($destSha -eq $newSha) {
        if ($stored -ne $newSha) { Write-ManifestEntry -Key $Name -Sha $newSha }
        Add-ManifestManagedKey -Key $Name
        return 'current'
    }
    if ($stored -and $destSha -eq $stored) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $Name -Sha $newSha
        Add-ManifestManagedKey -Key $Name
        return 'updated'
    }
    # Not ours, or ours with local edits. While it is tracked, keep the key so
    # the prune does not delete an edited copy either.
    if ($stored) { Add-ManifestManagedKey -Key $Name }
    Copy-Item -LiteralPath $NewFile -Destination (Join-Path $CodexHome $Aside) -Force
    Write-ManifestEntry -Key $Aside -Sha $newSha
    Add-ManifestManagedKey -Key $Aside
    return 'aside'
}

function Write-CodexTrustNotice {
    param([bool]$Changed)
    Write-Host ''
    Write-CodexNote 'Codex runs these guards only after you trust the hook: start codex, open /hooks, and trust the PreToolUse hook.' 'Yellow'
    Write-Host '  Until then the guards do not run, and codex exec skips them without a message.'
    if ($Changed) {
        Write-Host '  This run changed the hook definition in hooks.json, so trust it again if you had trusted it before.'
    }
    Write-Host '  Codex hashes the hook definition (command, matcher, timeout), not the guard scripts:'
    Write-Host '  a reinstall that changes only the scripts keeps the trust, and Codex does not ask again.'
}

# Test-CodexTarget -RepoDir <dir>
# Compares the installed Codex target with the repository. Returns
# @{ Ok; Diff; Miss } and prints one line per check.
function Test-CodexTarget {
    param([Parameter(Mandatory)][string]$RepoDir)
    $codexHome = Get-CodexTargetHome
    $hooksDir = Join-Path $codexHome 'hooks'
    $result = @{ Ok = 0; Diff = 0; Miss = 0 }

    Write-CodexNote "Codex target: $codexHome"
    $pairs = [System.Collections.Generic.List[object]]::new()
    $pairs.Add(@((Join-Path $RepoDir 'adapters' 'codex' 'hooks' $script:CodexTargetEntry), (Join-Path $hooksDir $script:CodexTargetEntry), "codex hooks/$($script:CodexTargetEntry)"))
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $RepoDir 'core' 'guards') -Filter '*.ps1' -File | Sort-Object Name)) {
        $pairs.Add(@($f.FullName, (Join-Path $hooksDir 'guards' $f.Name), "codex hooks/guards/$($f.Name)"))
    }
    foreach ($p in $pairs) {
        if (-not (Test-Path -LiteralPath $p[1] -PathType Leaf)) {
            Write-CodexNote "MISS: $($p[2])" 'Yellow'
            $result.Miss++
        } elseif ((Get-CodexSyncText $p[0]) -ceq (Get-CodexSyncText $p[1])) {
            Write-CodexNote "SYNC: $($p[2])" 'Green'
            $result.Ok++
        } else {
            Write-CodexNote "DIFF: $($p[2])" 'Red'
            $result.Diff++
        }
    }

    # The registration counts when hooks.json holds a PreToolUse command that
    # runs the installed entry. The aside file is a difference: Codex does not
    # read it.
    $label = 'codex hooks.json (PreToolUse registration)'
    $entry = Join-Path $hooksDir $script:CodexTargetEntry
    $registered = $false
    $hooksJson = Join-Path $codexHome 'hooks.json'
    if (Test-Path -LiteralPath $hooksJson -PathType Leaf) {
        try {
            $doc = Get-Content -LiteralPath $hooksJson -Raw | ConvertFrom-Json -ErrorAction Stop
            foreach ($group in @($doc.hooks.PreToolUse)) {
                foreach ($h in @($group.hooks)) {
                    if ($h.type -eq 'command' -and $h.command -is [string] -and $h.command.Contains($entry)) { $registered = $true }
                }
            }
        } catch { $registered = $false }
    }
    if ($registered) {
        Write-CodexNote "SYNC: $label" 'Green'
        $result.Ok++
    } elseif (Test-Path -LiteralPath (Join-Path $codexHome $script:CodexTargetAside) -PathType Leaf) {
        Write-CodexNote "DIFF: $label -- not registered in hooks.json; merge $(Join-Path $codexHome $script:CodexTargetAside) into it (docs/guides/CODEX.md)" 'Red'
        $result.Diff++
    } else {
        Write-CodexNote "MISS: $label" 'Yellow'
        $result.Miss++
    }

    # AGENTS.md counts when it is the shared text rendered for one of the
    # content-language policies; the aside file is a difference.
    . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
    $label = 'codex AGENTS.md (shared instructions)'
    $agentsMd = Join-Path $codexHome 'AGENTS.md'
    if (-not (Test-Path -LiteralPath $agentsMd -PathType Leaf)) {
        Write-CodexNote "MISS: $label" 'Yellow'
        $result.Miss++
    } else {
        $matched = $null
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "codex-verify-$([guid]::NewGuid()).md"
        try {
            foreach ($policy in (Get-AllPolicyValues)) {
                Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $policy
                if ((Get-CodexSyncText $tmp) -ceq (Get-CodexSyncText $agentsMd)) { $matched = $policy; break }
            }
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        if ($matched) {
            Write-CodexNote "SYNC: $label (rendered: $matched)" 'Green'
            $result.Ok++
        } elseif (Test-Path -LiteralPath (Join-Path $codexHome $script:CodexTargetAgentsAside) -PathType Leaf) {
            Write-CodexNote "DIFF: $label -- AGENTS.md is not the shared text; it is in $(Join-Path $codexHome $script:CodexTargetAgentsAside), which Codex does not read" 'Red'
            $result.Diff++
        } else {
            Write-CodexNote "DIFF: $label" 'Red'
            $result.Diff++
        }
    }

    # Trust is reported, never counted (see the header of codex-target.sh).
    $config = Join-Path $codexHome 'config.toml'
    $hasRecord = $false
    if (Test-Path -LiteralPath $config -PathType Leaf) {
        $hasRecord = (Get-Content -LiteralPath $config -Raw) -match 'hooks\.json:pre_tool_use:'
    }
    if (-not $hasRecord) {
        Write-CodexNote "TRUST: no Codex trust record for a hooks.json PreToolUse hook in $config;" 'Yellow'
        Write-Host '  the guards do not run until you trust them: start codex, open /hooks, trust the PreToolUse hook.'
    } else {
        Write-CodexNote 'TRUST: not checked -- config.toml holds a trust record, but whether it matches the current' 'Yellow'
        Write-Host '  hook definition cannot be computed here. Start codex and open /hooks: the PreToolUse hook'
        Write-Host "  of $hooksJson must show as trusted, not as new or modified."
    }
    return $result
}

function Get-CodexSyncText {
    param([string]$Path)
    return ([System.IO.File]::ReadAllText($Path)).TrimStart([char]0xFEFF).Replace("`r`n", "`n")
}
