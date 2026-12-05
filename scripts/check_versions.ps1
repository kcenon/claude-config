# Verify each consumer file's declared version matches VERSION_MAP.yml.
# Exits non-zero on drift. Each field tracks an independent SemVer.
#
# Consumers:
#   suite           -> README.md, README.ko.md (status-line release link),
#                      docs/guides/INSTALLATION.md, docs/guides/INSTALLATION.ko.md
#                      (GITHUB_REF pins), bootstrap.sh, bootstrap.ps1
#   plugin          -> plugin/.claude-plugin/plugin.json
#   plugin-lite     -> plugin-lite/.claude-plugin/plugin.json
#   settings-schema -> global/settings.json, global/settings.windows.json
#
# Usage: pwsh scripts/check_versions.ps1

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $ScriptDir
$MapFile = Join-Path $RootDir 'VERSION_MAP.yml'

if (-not (Test-Path -LiteralPath $MapFile -PathType Leaf)) {
    Write-Error "VERSION_MAP.yml not found at $MapFile"
    exit 1
}

function Read-MapField {
    param([string]$Key)
    $line = Get-Content -LiteralPath $MapFile | Where-Object { $_ -match "^${Key}:" } | Select-Object -First 1
    if (-not $line) {
        Write-Error "field '$Key' not found in VERSION_MAP.yml"
        exit 1
    }
    if ($line -match "^${Key}:\s*([^\s#]+)") {
        return $Matches[1]
    }
    Write-Error "failed to parse field '$Key'"
    exit 1
}

$Suite          = Read-MapField 'suite'
$Plugin         = Read-MapField 'plugin'
$PluginLite     = Read-MapField 'plugin-lite'
$SettingsSchema = Read-MapField 'settings-schema'
$Hooks          = Read-MapField 'hooks'

$drift = 0

function Test-JsonVersion {
    param([string]$File, [string]$Expected, [string]$Label)
    $path = Join-Path $RootDir $File
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "FAIL: consumer missing: $File" -ForegroundColor Red
        $script:drift = 1
        return
    }
    $line = Get-Content -LiteralPath $path | Where-Object { $_ -match '"version"\s*:' } | Select-Object -First 1
    if ($line -match '"version"\s*:\s*"([^"]+)"') {
        $actual = $Matches[1]
        if ($actual -ne $Expected) {
            Write-Host "FAIL: $File version=$actual, VERSION_MAP[$Label]=$Expected" -ForegroundColor Red
            $script:drift = 1
        }
    } else {
        Write-Host "FAIL: $File has no version field" -ForegroundColor Red
        $script:drift = 1
    }
}

# Every release link in the README must name the suite version, in the label
# and in the tag (#931: the status line replaced the shields.io badge).
function Test-ReadmeRelease {
    param([string]$File, [string]$Expected)
    $path = Join-Path $RootDir $File
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "FAIL: consumer missing: $File" -ForegroundColor Red
        $script:drift = 1
        return
    }
    $content = Get-Content -LiteralPath $path -Raw
    $links = [regex]::Matches($content,
        '\[v(\d+\.\d+\.\d+)\]\(https://github\.com/kcenon/common_harness/releases/tag/v(\d+\.\d+\.\d+)\)')
    if ($links.Count -eq 0) {
        Write-Host "FAIL: $File has no release link" -ForegroundColor Red
        $script:drift = 1
        return
    }
    foreach ($link in $links) {
        $label = $link.Groups[1].Value
        $tag = $link.Groups[2].Value
        if ($label -ne $Expected -or $tag -ne $Expected) {
            Write-Host "FAIL: $File release link=[v$label](.../tag/v$tag), VERSION_MAP[suite]=$Expected" -ForegroundColor Red
            $script:drift = 1
        }
    }
}

function Test-BootstrapRefBash {
    param([string]$File, [string]$Expected)
    $path = Join-Path $RootDir $File
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "FAIL: consumer missing: $File" -ForegroundColor Red
        $script:drift = 1
        return
    }
    $content = Get-Content -LiteralPath $path -Raw
    if ($content -match 'GITHUB_REF="\$\{GITHUB_REF:-v(\d+\.\d+\.\d+)\}"') {
        $actual = $Matches[1]
        if ($actual -ne $Expected) {
            Write-Host "FAIL: $File GITHUB_REF=$actual, VERSION_MAP[suite]=$Expected" -ForegroundColor Red
            $script:drift = 1
        }
    } else {
        Write-Host "FAIL: $File has no default GITHUB_REF pin" -ForegroundColor Red
        $script:drift = 1
    }
}

function Test-BootstrapRefPowerShell {
    param([string]$File, [string]$Expected)
    $path = Join-Path $RootDir $File
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "FAIL: consumer missing: $File" -ForegroundColor Red
        $script:drift = 1
        return
    }
    $content = Get-Content -LiteralPath $path -Raw
    if ($content -match "else\s*\{\s*'v(\d+\.\d+\.\d+)'\s*\}") {
        $actual = $Matches[1]
        if ($actual -ne $Expected) {
            Write-Host "FAIL: $File GITHUB_REF=$actual, VERSION_MAP[suite]=$Expected" -ForegroundColor Red
            $script:drift = 1
        }
    } else {
        Write-Host "FAIL: $File has no default GITHUB_REF pin" -ForegroundColor Red
        $script:drift = 1
    }
}

function Test-ReadmeGitHubRefPins {
    param([string]$File, [string]$Expected)
    $path = Join-Path $RootDir $File
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-Host "FAIL: consumer missing: $File" -ForegroundColor Red
        $script:drift = 1
        return
    }
    $actuals = @()
    Get-Content -LiteralPath $path |
        Where-Object { $_ -match 'GITHUB_REF' } |
        ForEach-Object {
            foreach ($match in [regex]::Matches($_, 'v(\d+\.\d+\.\d+)')) {
                $actuals += $match.Groups[1].Value
            }
        }
    $actuals = @($actuals | Sort-Object -Unique)
    if ($actuals.Count -eq 0) {
        Write-Host "FAIL: $File has no GITHUB_REF version pin" -ForegroundColor Red
        $script:drift = 1
        return
    }
    foreach ($actual in $actuals) {
        if ($actual -ne $Expected) {
            Write-Host "FAIL: $File GITHUB_REF pin=$actual, VERSION_MAP[suite]=$Expected" -ForegroundColor Red
            $script:drift = 1
        }
    }
}

Test-JsonVersion 'plugin/.claude-plugin/plugin.json'      $Plugin         'plugin'
Test-JsonVersion 'plugin-lite/.claude-plugin/plugin.json' $PluginLite     'plugin-lite'
Test-JsonVersion 'global/settings.json'                   $SettingsSchema 'settings-schema'
Test-JsonVersion 'global/settings.windows.json'           $SettingsSchema 'settings-schema'
Test-ReadmeRelease 'README.md'    $Suite
Test-ReadmeRelease 'README.ko.md' $Suite
Test-BootstrapRefBash 'bootstrap.sh'       $Suite
Test-BootstrapRefPowerShell 'bootstrap.ps1' $Suite
Test-ReadmeGitHubRefPins 'docs/guides/INSTALLATION.md'    $Suite
Test-ReadmeGitHubRefPins 'docs/guides/INSTALLATION.ko.md' $Suite

# hooks has no consumer file to mirror; validate only that the declared value
# is well-formed SemVer so the field cannot silently rot (deep-audit P1).
if ($Hooks -notmatch '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$') {
    Write-Host "FAIL: hooks=$Hooks is not valid SemVer in VERSION_MAP.yml" -ForegroundColor Red
    $drift = 1
}

if ($drift -eq 0) {
    Write-Host "check_versions: OK"
    Write-Host "  suite=$Suite  plugin=$Plugin  plugin-lite=$PluginLite  settings-schema=$SettingsSchema  hooks=$Hooks"
    exit 0
}

Write-Host ""
Write-Host "check_versions: drift detected. Update consumers to match VERSION_MAP.yml," -ForegroundColor Red
Write-Host "or run scripts/sync_versions.ps1 to auto-propagate map values to consumers." -ForegroundColor Red
exit 2
