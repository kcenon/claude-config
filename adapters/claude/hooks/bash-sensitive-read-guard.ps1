#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'CommonHelpers.psm1') -Force -WarningAction SilentlyContinue

# bash-sensitive-read-guard.ps1
# Blocks reading sensitive files via the Bash tool channel on Windows.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always - decision is in JSON)
#
# Claude Code entry (#1077). The patterns live in the core guard,
# core/guards/bash-sensitive-read-guard.ps1, installed as
# ~/.claude/hooks/guards/bash-sensitive-read-guard.ps1; its header says why
# this guard is Windows-only (#964). This file reads the hook payload,
# dot-sources the core guard into this process (no new pwsh), and answers in
# Claude Code's JSON.

$json = Read-HookInput
if (-not $json) {
    New-HookAllowResponse
    exit 0
}

$cmd = ''
try { $cmd = [string]$json.tool_input.command } catch {}
if ([string]::IsNullOrEmpty($cmd)) {
    New-HookAllowResponse
    exit 0
}

function Respond-Deny {
    param([string]$Reason)
    New-HookDenyResponse -Reason $Reason
    exit 0
}

function Respond-Allow {
    New-HookAllowResponse
    exit 0
}

# The core guard: beside this file once installed (hooks/guards/), three levels
# up in the repository (core/guards/). Without it there is no verdict: deny.
$coreGuard = Join-Path $PSScriptRoot 'guards' 'bash-sensitive-read-guard.ps1'
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    $coreGuard = Join-Path $PSScriptRoot '..' '..' '..' 'core' 'guards' 'bash-sensitive-read-guard.ps1'
}
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    Respond-Deny "bash-sensitive-read-guard: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')) - denying for safety (fail-closed)"
}
. $coreGuard

Invoke-BashSensitiveReadGuard -cmd $cmd
