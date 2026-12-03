#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'CommonHelpers.psm1') -Force -WarningAction SilentlyContinue

# dangerous-command-guard.ps1
# Denies irreversible shell operations and asks before destructive local ones.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always - decision is in JSON)
# Response format: hookSpecificOutput with hookEventName
#
# Claude Code entry (#1077). The rules live in the core guard,
# core/guards/dangerous-command-guard.ps1, installed as
# ~/.claude/hooks/guards/dangerous-command-guard.ps1; its header documents the
# decision tiers, which mirror the bash twin. This file reads the hook payload,
# dot-sources the core guard into this process (no new pwsh), and answers in
# Claude Code's JSON through the four verdict functions below.
#
# Only deny and ask decisions are logged
# to ${env:CLAUDE_LOG_DIR}/dangerous-command-guard.log (defaults to
# ~/.claude/logs). Plain allows emit the minimal allow JSON (#715).
#
# Opt-in resolve mode (#1094), CLAUDE_GUARD_ASK_MODE=resolve: an ask with a
# remedy is answered deny, with the reason and the steps that remove the
# concern; an ask without one stays ask. When the installer's auto mode profile
# is on (CLAUDE_GUARD_AUTO_PROFILE=1) and the hook input reports
# permission_mode "auto", an ask without a remedy and an allow give no decision
# (logged as defer), so that the auto mode classifier judges the call. Unset or
# any other value: as before.

$logDir = if ($env:CLAUDE_LOG_DIR) { $env:CLAUDE_LOG_DIR } else { Join-Path $HOME '.claude/logs' }
$logFile = Join-Path $logDir 'dangerous-command-guard.log'

function Write-Decision {
    param(
        [string]$Decision,
        [string]$Reason,
        [string]$Command
    )
    try {
        if (-not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $entry = [ordered]@{
            ts       = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            decision = $Decision
            reason   = $Reason
            command  = $Command
        }
        ($entry | ConvertTo-Json -Compress -Depth 3) | Out-File -FilePath $logFile -Append -Encoding utf8
    } catch {
        # Best-effort; never fail the decision on a logging failure.
    }
}

function Respond-Deny {
    param([string]$Reason)
    Write-Decision -Decision 'deny' -Reason $Reason -Command $CMD
    New-HookDenyResponse -Reason $Reason
    exit 0
}

function Respond-Ask {
    param([string]$Reason, [string]$Remedy = '')
    # Opt-in resolve mode (#1094): an ask with a remedy is refused with the
    # steps that remove its concern; in auto mode an ask without one is left
    # to the auto mode classifier. Never an allow.
    if ($resolveMode) {
        if ($Remedy) { Respond-Deny (Get-GuardResolveReason -Reason $Reason -Remedy $Remedy) }
        if ($defersToClassifier) {
            Write-Decision -Decision 'defer' -Reason $Reason -Command $CMD
            exit 0
        }
    }
    Write-Decision -Decision 'ask' -Reason $Reason -Command $CMD
    New-HookAskResponse -Reason $Reason
    exit 0
}

function Respond-Allow {
    # Plain allow is silent on stdout (issue #715) and not logged (#964).
    # In resolve mode under auto mode, no decision: an allow would skip the
    # auto mode classifier (#1094).
    if ($defersToClassifier) { exit 0 }
    New-HookAllowResponse
    exit 0
}

function Respond-AllowWithContext {
    # Warning-class allow: the context has decision value for the model
    # (e.g. degraded coarse-scan inspection), so it stays on stdout.
    param([string]$Reason)
    if ($defersToClassifier) {
        New-HookNoDecisionResponse -AdditionalContext $Reason
        exit 0
    }
    New-HookAllowResponse -AdditionalContext $Reason
    exit 0
}

$resolveMode = $false
$defersToClassifier = $false
$json = Read-HookInput
$CMD = $null

if (-not $json) {
    Respond-Deny 'Failed to parse hook input - denying for safety (fail-closed)'
}

try {
    $CMD = $json.tool_input.command
} catch {}

# CLAUDE_GUARD_ASK_MODE=resolve (#1094), from the env block of settings.json;
# unset or any other value keeps the asks.
$resolveMode = Test-GuardResolveMode
$defersToClassifier = Test-GuardDefersToClassifier -HookInput $json

if (-not $CMD) {
    $CMD = $env:CLAUDE_TOOL_INPUT
}
$CMD = [string]$CMD

# The work tree checks resolve paths against the session directory the hook
# input reports, falling back to the hook process directory.
$hookCwd = ''
try { $hookCwd = [string]$json.cwd } catch {}
if ([string]::IsNullOrEmpty($hookCwd)) { $hookCwd = (Get-Location).Path }

# The core guard: beside this file once installed (hooks/guards/), three levels
# up in the repository (core/guards/). Without it there is no verdict: deny.
$coreGuard = Join-Path $PSScriptRoot 'guards' 'dangerous-command-guard.ps1'
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    $coreGuard = Join-Path $PSScriptRoot '..' '..' '..' 'core' 'guards' 'dangerous-command-guard.ps1'
}
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    Respond-Deny "dangerous-command-guard: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')) - denying for safety (fail-closed)"
}
. $coreGuard

Invoke-DangerousCommandGuard -CMD $CMD -hookCwd $hookCwd
