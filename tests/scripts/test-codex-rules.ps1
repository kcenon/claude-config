#!/usr/bin/env pwsh
#Requires -Version 7.0
# test-codex-rules.ps1
# PowerShell counterpart of test-codex-rules.sh (#1078): the Codex command
# rules adapters/codex/rules/default.rules against
#   1. the PowerShell core guards, through the Codex entry
#      adapters/codex/hooks/pre-tool-use.ps1: every command a rule forbids must
#      be blocked by the guards too;
#   2. Codex itself, with `codex execpolicy check`, where codex is installed.
#      Without it these cases print "codex not found: not run" and are not
#      counted; the grammar is checked by tests/scripts/test_codex_config.py.
# CODEX_BIN names the codex to use; else codex on PATH. It runs with a
# temporary CODEX_HOME and HOME, and execpolicy check calls no model.
#
# Each case names the defect it catches.
#
# Run: pwsh -NoProfile -File tests/scripts/test-codex-rules.ps1

$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
$Rules = Join-Path $RepoRoot 'adapters' 'codex' 'rules' 'default.rules'
$Entry = Join-Path $RepoRoot 'adapters' 'codex' 'hooks' 'pre-tool-use.ps1'
$script:Passed = 0
$script:Failed = 0
function Pass { param([string]$L) $script:Passed++; Write-Host "  PASS: $L" }
function Fail { param([string]$L) $script:Failed++; Write-Host "  FAIL: $L" }

$Tmp = Join-Path ([System.IO.Path]::GetTempPath()) "codex-rules-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $Tmp -Force | Out-Null
$InFile = Join-Path $Tmp 'in'
$OutFile = Join-Path $Tmp 'out'
$ErrFile = Join-Path $Tmp 'err'
$Cwd = Join-Path $Tmp 'cwd'
New-Item -ItemType Directory -Path $Cwd -Force | Out-Null

# The examples of each rule. The rules file keeps each list on one line, as
# test_codex_config.py parses it; a rule without examples fails there.
function Get-RuleExamples {
    $text = [System.IO.File]::ReadAllText($Rules)
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($call in [regex]::Matches($text, '(?ms)^prefix_rule\((.*?)^\)')) {
        $body = $call.Groups[1].Value
        $decision = 'allow'
        $m = [regex]::Match($body, '(?m)^\s*decision\s*=\s*"([^"]*)"')
        if ($m.Success) { $decision = $m.Groups[1].Value }
        foreach ($kind in 'match', 'not_match') {
            $m = [regex]::Match($body, "(?m)^\s*$kind\s*=\s*\[(.*)\]")
            if (-not $m.Success) { continue }
            foreach ($s in [regex]::Matches($m.Groups[1].Value, '"([^"]*)"')) {
                $list.Add([pscustomobject]@{ Kind = $kind; Decision = $decision; Command = $s.Groups[1].Value })
            }
        }
    }
    return $list
}

try {
    $examples = Get-RuleExamples
    Write-Host '=== the guards block every command a rule forbids ==='
    $n = 0
    foreach ($ex in $examples) {
        if ($ex.Kind -ne 'match' -or $ex.Decision -ne 'forbidden') { continue }
        $n++
        $payload = @{ hook_event_name = 'PreToolUse'; tool_name = 'Bash'; tool_input = @{ command = $ex.Command }; cwd = $Cwd } | ConvertTo-Json -Compress -Depth 5
        [System.IO.File]::WriteAllText($InFile, $payload)
        $p = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList @('-NoProfile', '-File', $Entry) `
            -RedirectStandardInput $InFile -RedirectStandardOutput $OutFile -RedirectStandardError $ErrFile `
            -NoNewWindow -PassThru -Wait
        $err = ([System.IO.File]::ReadAllText($ErrFile)).Trim()
        # Defect: a rule forbids a command the Windows guards allow.
        if ($p.ExitCode -eq 2 -and $err) { Pass "blocked by the guards too: $($ex.Command)" }
        else { Fail "the guards do not block a command a rule forbids (exit $($p.ExitCode)): $($ex.Command)" }
    }
    # Defect: the examples were not read, so the loop above checked nothing.
    if ($n -gt 0) { Pass "$n forbidden examples were checked" } else { Fail 'no forbidden example was read' }

    Write-Host ''
    Write-Host '=== codex execpolicy check ==='
    $codex = $env:CODEX_BIN
    if (-not $codex) {
        $cmd = Get-Command codex -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $codex = $cmd.Source }
    }
    if (-not $codex) {
        Write-Host '  codex not found: not run'
        Write-Host '  (the codex cases were not run; they are not counted)'
    } else {
        $prevHome = $env:HOME; $prevCodexHome = $env:CODEX_HOME; $prevProfile = $env:USERPROFILE
        $env:CODEX_HOME = Join-Path $Tmp 'codex-home'
        $env:HOME = Join-Path $Tmp 'home'
        $env:USERPROFILE = $env:HOME
        New-Item -ItemType Directory -Path $env:CODEX_HOME, $env:HOME -Force | Out-Null
        try {
            Write-Host "  using $codex ($(& $codex --version 2>$null))"
            $null = & $codex execpolicy check --rules $Rules -- true 2>&1
            # Defect: Codex refuses the file, so none of the rules applies.
            if ($LASTEXITCODE -eq 0) { Pass 'codex loads the rules file' } else { Fail 'codex refuses the rules file' }
            foreach ($ex in $examples) {
                $words = $ex.Command -split ' '
                $out = (& $codex execpolicy check --rules $Rules -- @words 2>&1) -join "`n"
                $got = 'error'
                try { $doc = $out | ConvertFrom-Json; $got = if ($doc.decision) { $doc.decision } else { 'none' } } catch { }
                if ($ex.Kind -eq 'match') {
                    # Defect: Codex does not apply the decision the rule declares.
                    if ($got -eq $ex.Decision) { Pass "codex: $got`: $($ex.Command)" } else { Fail "codex: expected $($ex.Decision), got $got`: $($ex.Command)" }
                } else {
                    # Defect: a rule catches a command it should leave alone.
                    if ($got -eq 'none') { Pass "codex: no rule matches: $($ex.Command)" } else { Fail "codex: expected no match, got $got`: $($ex.Command)" }
                }
            }
        } finally {
            $env:HOME = $prevHome; $env:CODEX_HOME = $prevCodexHome; $env:USERPROFILE = $prevProfile
        }
    }
} finally {
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Failed -gt 0) { exit 1 }
exit 0
