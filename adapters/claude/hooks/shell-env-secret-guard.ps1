#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'CommonHelpers.psm1') -Force -WarningAction SilentlyContinue

# shell-env-secret-guard.ps1
# Blocks Bash commands that would print or dump secret-bearing environment
# variables into the transcript.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always - decision is in JSON)
#
# Claude Code entry (#1077). The rules live in the core guard,
# core/guards/shell-env-secret-guard.ps1, installed as
# ~/.claude/hooks/guards/shell-env-secret-guard.ps1; its header gives the
# rationale and says why the guard is Windows-only (#964). This file reads the
# hook payload, dot-sources the core guard into this process (no new pwsh),
# answers in Claude Code's JSON and writes the decision log.
#
# Only deny and allow-warn decisions are logged, to
# ${env:CLAUDE_LOG_DIR}/shell-env-secret-guard.log (defaults to ~/.claude/logs).

$logDir  = if ($env:CLAUDE_LOG_DIR) { $env:CLAUDE_LOG_DIR } else { Join-Path $HOME '.claude/logs' }
$logFile = Join-Path $logDir 'shell-env-secret-guard.log'

function Write-Decision {
    param([string]$Decision, [string]$Reason, [string]$Command)
    try {
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $entry = [ordered]@{
            ts       = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            decision = $Decision
            reason   = $Reason
            command  = $Command
        }
        ($entry | ConvertTo-Json -Compress -Depth 3) | Out-File -FilePath $logFile -Append -Encoding utf8
    } catch { }
}

$json = Read-HookInput
if (-not $json) {
    # Fail-open: dangerous-command-guard in the same chain is fail-closed on
    # unparseable input, so this one stays quiet to avoid double-denial noise.
    New-HookAllowResponse
    exit 0
}

$CMD = $null
try { $CMD = [string]$json.tool_input.command } catch {}
if (-not $CMD) { $CMD = $env:CLAUDE_TOOL_INPUT }
if ([string]::IsNullOrWhiteSpace($CMD)) {
    New-HookAllowResponse
    exit 0
}

function Respond-Deny {
    param([string]$Reason)
    Write-Decision -Decision 'deny' -Reason $Reason -Command $CMD
    New-HookDenyResponse -Reason $Reason
    exit 0
}

function Respond-AllowWithContext {
    param([string]$Reason)
    Write-Decision -Decision 'allow-warn' -Reason $Reason -Command $CMD
    New-HookAllowResponse -AdditionalContext $Reason
    exit 0
}

# A plain allow is not logged (#1040), as in dangerous-command-guard (#964):
# one line per Bash call, each with the whole command, grew without bound.
function Respond-Allow {
    New-HookAllowResponse
    exit 0
}

# The core guard: beside this file once installed (hooks/guards/), three levels
# up in the repository (core/guards/). Without it there is no verdict: deny.
$coreGuard = Join-Path $PSScriptRoot 'guards' 'shell-env-secret-guard.ps1'
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    $coreGuard = Join-Path $PSScriptRoot '..' '..' '..' 'core' 'guards' 'shell-env-secret-guard.ps1'
}
if (-not (Test-Path -LiteralPath $coreGuard -PathType Leaf)) {
    Respond-Deny "shell-env-secret-guard: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')) - denying for safety (fail-closed)"
}
. $coreGuard

Invoke-ShellEnvSecretGuard -CMD $CMD
