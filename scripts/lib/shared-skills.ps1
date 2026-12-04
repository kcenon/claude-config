# shared-skills.ps1
# The skills every coding agent can use (#1080). PowerShell counterpart of
# scripts/lib/shared-skills.sh, dot-sourced by
# scripts/lib/shared-instructions.ps1. The header of the .sh file says what
# goes where and how the scope of a skill is read.
#
# Needs install-manifest.ps1 dot-sourced and $env:MANIFEST_PATH set by the
# caller.

# The names of the shared skills of the scope: those whose Claude Code copy
# tools/gen_skills.py puts under global/skills/_internal/ (global) or
# project/.claude/skills/ (project).
function Get-SharedSkillNames {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope
    )
    $claudeCopy = if ($Scope -eq 'global') {
        Join-Path $RepoDir 'global' 'skills' '_internal'
    } else {
        Join-Path $RepoDir 'project' '.claude' 'skills'
    }
    $src = Join-Path $RepoDir 'core' 'skills'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return @() }
    $names = @()
    foreach ($dir in (Get-ChildItem -LiteralPath $src -Directory | Sort-Object Name)) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName 'SKILL.md') -PathType Leaf)) { continue }
        if (Test-Path -LiteralPath (Join-Path $claudeCopy $dir.Name 'SKILL.md') -PathType Leaf) {
            $names += $dir.Name
        }
    }
    return $names
}

# Copies the shared skills of the scope through the caller's manifest. A
# checkout without core/skills/ installs nothing.
function Install-SharedSkills {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$KeyPrefix,
        [Parameter(Mandatory)][string]$Label
    )
    $src = Join-Path $RepoDir 'core' 'skills'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return }
    $names = @(Get-SharedSkillNames -RepoDir $RepoDir -Scope $Scope)
    foreach ($name in $names) {
        Copy-ManifestTree -SourceDir (Join-Path $src $name) -DestinationDir (Join-Path $Destination $name) -KeyPrefix "$KeyPrefix/$name"
    }
    Write-Host "  $Label installed ($($names.Count) shared skills)" -ForegroundColor Green
}
