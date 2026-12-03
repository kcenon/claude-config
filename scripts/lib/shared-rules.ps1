# shared-rules.ps1
# The rules and reference documents every coding agent reads on demand
# (#1082). PowerShell counterpart of scripts/lib/shared-rules.sh, dot-sourced
# by scripts/lib/shared-instructions.ps1. The header of the .sh file says what
# goes where.
#
# Needs install-manifest.ps1 dot-sourced and $env:MANIFEST_PATH set by the
# caller.

# Copies core/rules/ through the caller's manifest. A checkout without
# core/rules/ installs nothing.
function Install-SharedRules {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$KeyPrefix,
        [Parameter(Mandatory)][string]$Label
    )
    $src = Join-Path $RepoDir 'core' 'rules'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return }
    Copy-ManifestTree -SourceDir $src -DestinationDir $Destination -KeyPrefix $KeyPrefix
    Write-Host "  $Label installed (rules and reference documents read on demand)" -ForegroundColor Green
}
