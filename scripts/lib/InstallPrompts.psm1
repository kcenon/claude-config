# scripts/lib/InstallPrompts.psm1
# Shared installer prompts. Imported by bootstrap.ps1 and scripts/install.ps1.
# Mirror of scripts/lib/install-prompts.sh; both files are the single source
# of truth for prompt strings and value mappings. Drift between the two
# implementations is guarded by tests/scripts/test-installer-prompt-drift.sh.
#
# Mapping rationale (see docs/content-language-policy.md):
#   Agent Conversation Language fixes the language of Claude's dialogue.
#     English -> english
#     Korean  -> korean
#   Content Language fixes the language of artifacts (commits, PRs,
#   issues, comments, generated documents).
#     English -> english             (ASCII only, no Hangul)
#     Korean  -> exclusive_bilingual (per-artifact strict, no inline mix)
#   Legacy values korean_plus_english and any are not surfaced in the
#   simplified UI; advanced users may set them directly in settings.json.

# Internal helpers. PowerShell modules cannot see the importer's script
# scope by default, so we ship a self-contained Write-Info/Write-Warn
# pair styled to match the existing installers (Cyan for info, Yellow
# for warn).
function Script:Write-PromptInfo {
    param([string]$Message)
    Write-Host "  $Message" -ForegroundColor Cyan
}

function Script:Write-PromptWarn {
    param([string]$Message)
    Write-Host "  $Message" -ForegroundColor Yellow
}

function Show-LanguageProfilePrompt {
    # Non-interactive override mirrors the bash prompt_language_profile contract
    # (issue #762): AGENT_LANGUAGE / CONTENT_LANGUAGE are honored INDEPENDENTLY.
    # The -AgentLanguage / -ContentLanguage params default to the ambient env
    # vars (bash reads $AGENT_LANGUAGE / $CONTENT_LANGUAGE; the PowerShell twin
    # reads $env:AGENT_LANGUAGE / $env:CONTENT_LANGUAGE). The interactive block
    # runs only when BOTH are unset; presets are then re-applied over whatever
    # the prompt set, and the still-unset half falls back to the Hybrid default
    # (AGENT=korean / CONTENT=english) rather than being clobbered.
    [CmdletBinding()]
    param(
        [string]$AgentLanguage = $env:AGENT_LANGUAGE,
        [string]$ContentLanguage = $env:CONTENT_LANGUAGE
    )

    # Capture which values the caller preset before the prompt may overwrite.
    $agentPreset = if ([string]::IsNullOrEmpty($AgentLanguage)) { $null } else { $AgentLanguage }
    $contentPreset = if ([string]::IsNullOrEmpty($ContentLanguage)) { $null } else { $ContentLanguage }

    $resolvedAgent = $null
    $resolvedContent = $null

    # Run the interactive block only when BOTH are unset.
    if ($null -eq $agentPreset -and $null -eq $contentPreset) {
        Write-Host ""
        Script:Write-PromptInfo "Select Language Profile Preset:"
        Write-Host "  1) English Unified (Dialogue & Documents both in English)"
        Write-Host "  2) Korean Unified  (Each artifact Korean-only or English-only; no inline mix)"
        Write-Host "  3) Hybrid Mode     (Dialogue in Korean, Documents in English - default)"
        Write-Host ""

        $sel = Read-Host "Selection (1-3) [default: 3]"
        if ([string]::IsNullOrEmpty($sel)) { $sel = '3' }

        switch ($sel) {
            '1' { $resolvedAgent = 'english'; $resolvedContent = 'english' }
            '2' { $resolvedAgent = 'korean';  $resolvedContent = 'exclusive_bilingual' }
            '3' { $resolvedAgent = 'korean';  $resolvedContent = 'english' }
            default {
                Script:Write-PromptWarn "Unknown selection: $sel. Falling back to Hybrid Mode."
                $resolvedAgent = 'korean'; $resolvedContent = 'english'
            }
        }
    }

    # Re-apply presets over whatever the prompt set, then fill the still-unset
    # half from the Hybrid default. Each var is honored independently.
    if ($null -ne $agentPreset)   { $resolvedAgent = $agentPreset }
    if ($null -ne $contentPreset) { $resolvedContent = $contentPreset }
    if ([string]::IsNullOrEmpty($resolvedAgent))   { $resolvedAgent = 'korean' }
    if ([string]::IsNullOrEmpty($resolvedContent)) { $resolvedContent = 'english' }

    # Derive Display from the final AGENT_LANGUAGE. An if/elseif (not a switch
    # with quoted-literal arms) is used deliberately so this block does not
    # collide with the installer-prompt-drift test's static phrase extractor,
    # which scans for `'<policy>' { return '<phrase>' }` lines in this module.
    if ($resolvedAgent -eq 'english') {
        $agentDisplay = 'English'
    } else {
        $agentDisplay = 'Korean'
    }

    return [pscustomobject]@{
        AgentLanguage = $resolvedAgent
        AgentDisplay = $agentDisplay
        ContentLanguage = $resolvedContent
    }
}

function Get-PolicyPhrase {
    # Maps a CLAUDE_CONTENT_LANGUAGE value to the short phrase substituted
    # into rule documents at install time (issue #411).
    # Callers must pass -Policy explicitly: PowerShell modules have their
    # own $script: scope, so the importer's $script:contentLanguage is not
    # visible here. Empty input falls back to "english".
    [CmdletBinding()]
    param([string]$Policy = 'english')

    if (-not $Policy) { $Policy = 'english' }
    switch ($Policy) {
        'english'             { return 'English' }
        'korean_plus_english' { return 'English or Korean' }
        'exclusive_bilingual' { return 'English or Korean (document-exclusive)' }
        'any'                 { return 'any language' }
        default               { return 'English' }
    }
}

function Invoke-PolicyTemplate {
    # Renders a .md.tmpl file by replacing {{CONTENT_LANGUAGE_POLICY}},
    # {{AGENT_LANGUAGE_POLICY}}, and {{AGENT_LANGUAGE}} with their resolved
    # values and writes the result to $Destination as UTF-8 (no BOM).
    #
    # The three language values are passed explicitly: PowerShell modules
    # have their own $script: scope, so the importer's $script:contentLanguage
    # etc. are not visible here (mirrors Get-PolicyPhrase's -Policy contract).
    # Unset values fall back to safe defaults (issue #760), matching the bash
    # render_policy_tmpl ambient-default behavior.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [string]$ContentLanguage = 'english',
        [string]$AgentDisplay = 'Korean',
        [string]$AgentLanguage = 'korean'
    )
    if (-not $AgentDisplay)  { $AgentDisplay = 'Korean' }
    if (-not $AgentLanguage) { $AgentLanguage = 'korean' }
    $phrase = Get-PolicyPhrase -Policy $ContentLanguage

    $content = [System.IO.File]::ReadAllText($Source)
    $rendered = $content -replace '\{\{CONTENT_LANGUAGE_POLICY\}\}', $phrase
    $rendered = $rendered -replace '\{\{AGENT_LANGUAGE_POLICY\}\}', $AgentDisplay
    $rendered = $rendered -replace '\{\{AGENT_LANGUAGE\}\}', $AgentLanguage
    # Strip the developer-only tmpl-contract comment line so it never leaks
    # into the rendered .md, with parity to bash render_policy_tmpl's
    # `sed -e '/tmpl-contract/d'` (issue #771). The comment stays in the .tmpl.
    # `-notmatch` drops every line containing the marker; -join keeps LF endings
    # to match the bash renderer's line-oriented output.
    $rendered = (($rendered -split "`n") | Where-Object { $_ -notmatch 'tmpl-contract' }) -join "`n"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Destination, $rendered, $utf8NoBom)
}

function Invoke-PolicyTemplatesInDir {
    # Walks a directory, renders every *.md.tmpl to its *.md sibling,
    # then deletes the .tmpl source. Used after bulk copy of rules/.
    # Forwards the three language values to Invoke-PolicyTemplate so both
    # install.ps1 and bootstrap.ps1 render through this single source
    # (issue #760).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$ContentLanguage = 'english',
        [string]$AgentDisplay = 'Korean',
        [string]$AgentLanguage = 'korean'
    )
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-ChildItem -Path $Path -Filter '*.md.tmpl' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        $dest = $_.FullName.Substring(0, $_.FullName.Length - '.tmpl'.Length)
        Invoke-PolicyTemplate -Source $_.FullName -Destination $dest `
            -ContentLanguage $ContentLanguage -AgentDisplay $AgentDisplay -AgentLanguage $AgentLanguage
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
    }
}

function Get-AllPolicyValues {
    # Emits the four canonical CLAUDE_CONTENT_LANGUAGE values.
    # Used by the drift test to iterate without hard-coding the list.
    return @('english', 'korean_plus_english', 'exclusive_bilingual', 'any')
}

function Test-LegacyContentLanguage {
    # True when the given value is a legacy policy not surfaced in the
    # simplified UI. Used by installers to warn on existing settings.json
    # values that the operator may not realize are legacy.
    [CmdletBinding()]
    param([string]$Value)

    return ($Value -eq 'korean_plus_english') -or ($Value -eq 'any')
}

function Read-SettingsContentLanguage {
    # Reads the current CLAUDE_CONTENT_LANGUAGE value from a settings.json
    # file. Returns empty string when missing or unparseable. ConvertFrom-Json
    # is preferred; we fall back to a regex scan when the file is invalid
    # JSON to avoid masking installer state with parse errors.
    [CmdletBinding()]
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    try {
        $json = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json -ErrorAction Stop
        if ($json.env -and $json.env.CLAUDE_CONTENT_LANGUAGE) {
            return [string]$json.env.CLAUDE_CONTENT_LANGUAGE
        }
        return ''
    } catch {
        $line = (Select-String -LiteralPath $Path -Pattern '"CLAUDE_CONTENT_LANGUAGE"\s*:\s*"([^"]*)"' -List).Matches
        if ($line) { return $line[0].Groups[1].Value }
        return ''
    }
}

function Read-SettingsAgentLanguage {
    # Reads the current top-level ".language" value from a settings.json file.
    # Returns empty string when missing or unparseable. Mirrors
    # Read-SettingsContentLanguage for PowerShell reinstall parity with bash
    # read_settings_agent_language (issue #780).
    [CmdletBinding()]
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    try {
        $json = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json -ErrorAction Stop
        if ($json.language) {
            return [string]$json.language
        }
        return ''
    } catch {
        $line = (Select-String -LiteralPath $Path -Pattern '"language"\s*:\s*"([^"]*)"' -List).Matches
        if ($line) { return $line[0].Groups[1].Value }
        return ''
    }
}

function Seed-LanguageFromSettings {
    # Reinstall helper (issue #780). Fills AGENT_LANGUAGE / CONTENT_LANGUAGE
    # equivalents from an existing settings.json when they are unset, so a
    # PowerShell reinstall keeps the previously chosen policy instead of
    # resetting to the Hybrid default. Explicit env overrides win because only
    # unset values are filled. Returns the resolved values for callers to pass
    # to Show-LanguageProfilePrompt.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [string]$AgentLanguage = $env:AGENT_LANGUAGE,
        [string]$ContentLanguage = $env:CONTENT_LANGUAGE
    )

    $resolvedAgent = $AgentLanguage
    $resolvedContent = $ContentLanguage
    $seeded = $false

    if (Test-Path -LiteralPath $SettingsPath) {
        if ([string]::IsNullOrEmpty($resolvedAgent)) {
            $existingAgent = Read-SettingsAgentLanguage -Path $SettingsPath
            if (-not [string]::IsNullOrEmpty($existingAgent)) {
                $resolvedAgent = $existingAgent
                $seeded = $true
            }
        }
        if ([string]::IsNullOrEmpty($resolvedContent)) {
            $existingContent = Read-SettingsContentLanguage -Path $SettingsPath
            if (-not [string]::IsNullOrEmpty($existingContent)) {
                $resolvedContent = $existingContent
                $seeded = $true
            }
        }
    }

    if ($seeded) {
        $agentMsg = if ([string]::IsNullOrEmpty($resolvedAgent)) { '?' } else { $resolvedAgent }
        $contentMsg = if ([string]::IsNullOrEmpty($resolvedContent)) { '?' } else { $resolvedContent }
        Script:Write-PromptInfo "Existing language policy kept from settings.json (agent=$agentMsg, content=$contentMsg). Override with AGENT_LANGUAGE/CONTENT_LANGUAGE env or edit ~/.claude/settings.json."
    }

    return [pscustomobject]@{
        AgentLanguage = $resolvedAgent
        ContentLanguage = $resolvedContent
        Seeded = $seeded
    }
}

function Show-LegacySettingsWarning {
    # Prints a warning when settings.json holds a legacy CLAUDE_CONTENT_LANGUAGE
    # value the simplified UI no longer surfaces. Returns $true when warned.
    # Informational only - the installer continues with the new selection.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [string]$NewSelection = 'english'
    )

    $current = Read-SettingsContentLanguage -Path $SettingsPath
    if (-not (Test-LegacyContentLanguage -Value $current)) { return $false }

    Script:Write-PromptWarn "Legacy CLAUDE_CONTENT_LANGUAGE detected: '$current'"
    Script:Write-PromptWarn "  This value is still accepted by the validator but is no"
    Script:Write-PromptWarn "  longer surfaced in the installer UI. Your new selection"
    Script:Write-PromptWarn "  ('$NewSelection') will replace it. To keep '$current',"
    Script:Write-PromptWarn "  cancel now and edit ~/.claude/settings.json directly"
    Script:Write-PromptWarn "  without rerunning the installer."
    return $true
}

function Set-GitIdentitySeed {
    # Auto-fill the name/email placeholders in a git-identity.md from
    # `git config --global user.name` / `user.email`. PowerShell mirror of
    # seed_git_identity() in scripts/lib/install-prompts.sh (issue #777).
    #
    # Idempotent and non-destructive: no-op when the file is absent, when git
    # config lacks either value, or when the two field lines no longer hold
    # placeholders.
    #
    # Anchored to the `name:` and `email:` lines. The previous version replaced
    # the tokens document-wide, which also rewrote the sentence explaining what
    # the placeholders are -- "replace the `YOUR NAME` / `YOUR EMAIL`
    # placeholders by hand" came out naming the substituted values (#916). The
    # replacement is built by concatenation rather than by -replace, so a name
    # containing `$1` cannot be expanded as a substitution group; that is the
    # same concern the old literal String.Replace was chosen for.
    #
    # Returns a PSCustomObject with Name and Email when it seeded, or $null.
    # It cannot report through $script: variables: this is a module, so those
    # land in the module's scope and the importer reads empty strings -- which
    # is what install.ps1 and bootstrap.ps1 were printing.
    [CmdletBinding()]
    [OutputType([psobject])]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return $null }

    $name = (git config --global user.name 2>$null)
    $email = (git config --global user.email 2>$null)
    if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($email)) {
        return $null
    }
    $name = $name.Trim()
    $email = $email.Trim()

    # Split on "`n" only: each element keeps any trailing "`r", so re-joining
    # restores the file's original line endings byte for byte.
    $lines = (Get-Content -Raw -LiteralPath $Path) -split "`n"
    $changed = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^(name:\s*)YOUR NAME(\s*)$') {
            $lines[$i] = $Matches[1] + $name + $Matches[2]
            $changed = $true
        }
        elseif ($lines[$i] -match '^(email:\s*)YOUR EMAIL(\s*)$') {
            $lines[$i] = $Matches[1] + $email + $Matches[2]
            $changed = $true
        }
    }
    if (-not $changed) { return $null }

    Set-Content -LiteralPath $Path -Value ($lines -join "`n") -NoNewline
    return [pscustomobject]@{ Name = $name; Email = $email }
}

# ── Tool selection (#1083) ───────────────────────────────────
# PowerShell mirror of normalize_install_tools, detect_install_tools and
# resolve_install_tools in scripts/lib/install-prompts.sh. There is no prompt:
# the list comes from -Tools or INSTALL_TOOLS, else from the legacy
# INSTALL_CODEX, else from detection.

function ConvertTo-InstallToolList {
    # Returns the comma list in install order (claude before codex), each tool
    # once. Throws on a tool with no adapter, or on a list that names none.
    [OutputType([string])]
    param([AllowEmptyString()][string]$List)
    $claude = $false
    $codex = $false
    foreach ($item in (($List.ToLowerInvariant() -replace '\s', '') -split ',')) {
        switch -CaseSensitive ($item) {
            '' { }
            'claude' { $claude = $true }
            'codex' { $codex = $true }
            default { throw "unknown tool '$item' (known: claude, codex)" }
        }
    }
    $out = @()
    if ($claude) { $out += 'claude' }
    if ($codex) { $out += 'codex' }
    if ($out.Count -eq 0) { throw 'the tool list is empty (known: claude, codex)' }
    return ($out -join ',')
}

function Test-InstallTool {
    # True when the comma list names the tool.
    [OutputType([bool])]
    param([string]$List, [string]$Tool)
    return (@($List -split ',') -ccontains $Tool)
}

function Find-InstallTools {
    # The tools found on this machine: a tool counts when its command is on
    # PATH or when this repository installed it before (its install manifest
    # exists). claude when none is found.
    [OutputType([string])]
    param()
    $out = @()
    if ((Get-Command claude -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath (Join-Path $HOME '.claude' '.install-manifest.json') -PathType Leaf)) {
        $out += 'claude'
    }
    $codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
    if ((Get-Command codex -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath (Join-Path $codexHome '.install-manifest.json') -PathType Leaf)) {
        $out += 'codex'
    }
    if ($out.Count -eq 0) { return 'claude' }
    return ($out -join ',')
}

function Resolve-InstallTools {
    # Returns @{ Tools; Source } with Source explicit or detected. The explicit
    # list wins; then the legacy INSTALL_CODEX value (y: claude,codex; only:
    # codex; n: claude); then detection. Throws on a bad value.
    [OutputType([hashtable])]
    param([string]$Explicit = '', [string]$Legacy = '')
    if ($Explicit) {
        return @{ Tools = (ConvertTo-InstallToolList $Explicit); Source = 'explicit' }
    }
    if ($Legacy) {
        $list = switch -CaseSensitive ($Legacy) {
            'y' { 'claude,codex' }
            'only' { 'codex' }
            'n' { 'claude' }
            default { throw "INSTALL_CODEX must be y, only or n, not '$Legacy'" }
        }
        return @{ Tools = $list; Source = 'explicit' }
    }
    return @{ Tools = (Find-InstallTools); Source = 'detected' }
}

Export-ModuleMember -Function Show-LanguageProfilePrompt, Get-PolicyPhrase, Invoke-PolicyTemplate, Invoke-PolicyTemplatesInDir, Get-AllPolicyValues, Test-LegacyContentLanguage, Read-SettingsContentLanguage, Read-SettingsAgentLanguage, Seed-LanguageFromSettings, Show-LegacySettingsWarning, Set-GitIdentitySeed, ConvertTo-InstallToolList, Test-InstallTool, Find-InstallTools, Resolve-InstallTools
