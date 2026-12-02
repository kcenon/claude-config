#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'CommonHelpers.psm1') -Force -WarningAction SilentlyContinue

# merge-gate-guard.ps1
# Blocks gh pr merge commands when any PR check is not passing.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always - decision is in JSON)
# Response format: hookSpecificOutput with hookEventName
#
# Claude Code entry (#1077). The rule lives in the core guard,
# core/guards/merge-gate-guard.ps1, installed as
# ~/.claude/hooks/guards/merge-gate-guard.ps1; its header gives the allow and
# fail policies. This file reads the hook payload, dot-sources the core guard
# into this process (no new pwsh), and answers in Claude Code's JSON.

# --- Read input from stdin ---
$json = Read-HookInput

# Empty input: fail open - nothing to validate
if (-not $json) {
    New-HookAllowResponse
    exit 0
}

# Extract command
$CMD = $null
try { $CMD = $json.tool_input.command } catch {}
if (-not $CMD) { $CMD = $env:CLAUDE_TOOL_INPUT }

if (-not $CMD) {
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
# up in the repository (core/guards/). Without it the gate does not run; it
# fails open, as on a gh error, and says so to the model.
$coreGuard = Join-Path $PSScriptRoot 'guards' 'merge-gate-guard.ps1'
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    $coreGuard = Join-Path $PSScriptRoot '..' '..' '..' 'core' 'guards' 'merge-gate-guard.ps1'
}
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    New-HookAllowResponse -AdditionalContext "merge-gate-guard: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')), so the CI gate did not run (fail-open). Check the PR's checks yourself before merging."
    exit 0
}
. $coreGuard

Invoke-MergeGateGuard -CMD $CMD
