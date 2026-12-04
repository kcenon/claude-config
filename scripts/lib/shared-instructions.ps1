# shared-instructions.ps1
# The always-on instructions every coding agent reads, from one source (#1079).
# PowerShell counterpart of scripts/lib/shared-instructions.sh; dot-sourced by
# scripts/install.ps1, bootstrap.ps1, scripts/init-project.ps1 and
# scripts/lib/codex-target.ps1. The header of the .sh file says what goes where.
#
# Needs install-manifest.ps1 dot-sourced for the install functions.

$script:SharedInstructionsCodexLimit = 32768

if (-not (Get-Command Invoke-PolicyTemplate -ErrorAction SilentlyContinue)) {
    Import-Module (Join-Path $PSScriptRoot 'InstallPrompts.psm1') -Force -DisableNameChecking
}
. (Join-Path $PSScriptRoot 'shared-rules.ps1')
. (Join-Path $PSScriptRoot 'shared-skills.ps1')

function Get-SharedInstructionsHome {
    return (Join-Path $HOME '.agents')
}

# Renders core/instructions/<Scope>.md.tmpl for the content-language policy.
function Invoke-SharedInstructionsRender {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope,
        [Parameter(Mandatory)][string]$Destination,
        [string]$ContentLanguage = 'english'
    )
    $tmpl = Join-Path $RepoDir 'core' 'instructions' "$Scope.md.tmpl"
    if (-not (Test-Path -LiteralPath $tmpl -PathType Leaf)) {
        throw "shared instructions: template missing: $tmpl"
    }
    Invoke-PolicyTemplate -Source $tmpl -Destination $Destination -ContentLanguage $ContentLanguage
}

# Installs ~/.agents/instructions.md, ~/.agents/rules/ and ~/.agents/skills/
# under their own manifest. A local edit is kept, as for every other installed file; an
# unedited file the source no longer has is removed. Throws when it cannot
# install.
function Install-SharedInstructions {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [string]$ContentLanguage = 'english'
    )
    $agentsHome = Get-SharedInstructionsHome
    New-Item -ItemType Directory -Path $agentsHome -Force | Out-Null
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "shared-instructions_$([guid]::NewGuid()).md"
    $prevManifest = $env:MANIFEST_PATH
    $prevKeys = $script:ManifestManagedKeys
    try {
        Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $ContentLanguage
        $env:MANIFEST_PATH = Join-Path $agentsHome '.install-manifest.json'
        Reset-ManifestManagedKeys
        $dest = Join-Path $agentsHome 'instructions.md'
        if (Invoke-ManifestTrackedCopy -Src $tmp -Dest $dest -Key 'instructions.md') {
            Write-Host "  ~/.agents/instructions.md installed (shared instructions, policy phrase: $(Get-PolicyPhrase -Policy $ContentLanguage))" -ForegroundColor Green
        } else {
            Write-Host '  ~/.agents/instructions.md local changes preserved' -ForegroundColor Blue
        }
        Install-SharedRules -RepoDir $RepoDir -Destination (Join-Path $agentsHome 'rules') -KeyPrefix 'rules' -Label '~/.agents/rules/'
        Install-SharedSkills -RepoDir $RepoDir -Scope global -Destination (Join-Path $agentsHome 'skills') -KeyPrefix 'skills' -Label '~/.agents/skills/'
        # Every key of this manifest is managed above, so the prune removes
        # only files an earlier install wrote and this one does not. That
        # holds for every tool selection (#1083): each one installs the whole
        # shared tree through this function, and no adapter writes here.
        Invoke-ManifestPruneTracked -Root $agentsHome | Out-Null
        # A file edited since the last install was kept above; say which.
        $edited = Get-ManifestEditedKeys -Root $agentsHome
        if ($edited.Count -gt 0) {
            Write-Host "  ~/.agents: kept $($edited.Count) locally edited file(s); verify reports them as DIFF:" -ForegroundColor Yellow
            foreach ($key in $edited) { Write-Host "    ~/.agents/$key" }
        }
        if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { throw "~/.agents/instructions.md was not written" }
    } finally {
        $env:MANIFEST_PATH = $prevManifest
        $script:ManifestManagedKeys = $prevKeys
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

# True when the file holds the line @AGENTS.md. Claude Code reads a project's
# AGENTS.md by itself only when no CLAUDE.md exists, so a CLAUDE.md without
# this line hides the shared project rules from it.
function Test-ClaudeMdImportsAgents {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if ($line.TrimEnd("`r") -ceq '@AGENTS.md') { return $true }
    }
    return $false
}

function Write-SharedInstructionsImportWarning {
    param([string]$ProjectDir)
    $claudeMd = Join-Path $ProjectDir 'CLAUDE.md'
    if ((Test-Path -LiteralPath $claudeMd -PathType Leaf) -and -not (Test-ClaudeMdImportsAgents $claudeMd)) {
        Write-Host '  CLAUDE.md does not import AGENTS.md, so Claude Code does not read the shared project rules.' -ForegroundColor Yellow
        Write-Host "  Add this line to ${claudeMd}: @AGENTS.md"
    }
}

# Installs the project's AGENTS.md through the project manifest the caller set
# in $env:MANIFEST_PATH, the rule files its routing table names to
# .agents/rules/ and the shared project skills to .agents/skills/; then warns when the project's CLAUDE.md does not import it.
function Install-ProjectAgentsMd {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$ProjectDir,
        [string]$ContentLanguage = 'english'
    )
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "project-agents_$([guid]::NewGuid()).md"
    try {
        Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope project -Destination $tmp -ContentLanguage $ContentLanguage
        if (Invoke-ManifestTrackedCopy -Src $tmp -Dest (Join-Path $ProjectDir 'AGENTS.md') -Key 'AGENTS.md') {
            Write-Host "  AGENTS.md installed (shared project rules, policy phrase: $(Get-PolicyPhrase -Policy $ContentLanguage))" -ForegroundColor Green
        } else {
            Write-Host '  AGENTS.md local changes preserved' -ForegroundColor Blue
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    Install-SharedRules -RepoDir $RepoDir -Destination (Join-Path $ProjectDir '.agents' 'rules') -KeyPrefix '.agents/rules' -Label '.agents/rules/'
    Install-SharedSkills -RepoDir $RepoDir -Scope project -Destination (Join-Path $ProjectDir '.agents' 'skills') -KeyPrefix '.agents/skills' -Label '.agents/skills/'
    Write-SharedInstructionsImportWarning -ProjectDir $ProjectDir
}
