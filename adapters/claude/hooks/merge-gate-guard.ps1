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
#
# Opt-in resolve mode (#1094), CLAUDE_GUARD_ASK_MODE=resolve with the
# installer's auto mode profile (CLAUDE_GUARD_AUTO_PROFILE=1): when the hook
# input reports permission_mode "auto", an allow gives no decision instead, so
# that the auto mode classifier judges the merge; an allow would skip it. A
# deny stays a deny.

# --- Read input from stdin ---
$json = Read-HookInput

# Empty input: fail open - nothing to validate
if (-not $json) {
    New-HookAllowResponse
    exit 0
}

$defersToClassifier = Test-GuardDefersToClassifier -HookInput $json

# Extract command
$CMD = $null
try { $CMD = $json.tool_input.command } catch {}
if (-not $CMD) { $CMD = $env:CLAUDE_TOOL_INPUT }

if (-not $CMD) {
    if (-not $defersToClassifier) { New-HookAllowResponse }
    exit 0
}

function Respond-Deny {
    param([string]$Reason)
    New-HookDenyResponse -Reason $Reason
    exit 0
}

function Respond-Allow {
    if (-not $defersToClassifier) { New-HookAllowResponse }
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
    $note = "merge-gate-guard: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')), so the CI gate did not run (fail-open). Check the PR's checks yourself before merging."
    if ($defersToClassifier) { New-HookNoDecisionResponse -AdditionalContext $note }
    else { New-HookAllowResponse -AdditionalContext $note }
    exit 0
}
. $coreGuard

Invoke-MergeGateGuard -CMD $CMD
