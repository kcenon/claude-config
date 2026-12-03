#Requires -Version 7.0
# pre-tool-use.ps1
# Codex CLI entry for the core guards (#1078), PowerShell twin of
# pre-tool-use.sh.
# Hook Type: Codex PreToolUse, registered with the matcher "Bash"
# Exit codes: 0 allow (no output), 2 block (the reason on stderr)
#
# Reads the hook input Codex writes on stdin, runs the PowerShell core guards
# of core/guards/ as CLIs on tool_input.command, and answers in the one
# contract Codex honours for a block: exit code 2 with a non-empty reason on
# stderr (docs/design/tool-neutral-layout.md, X4, X5). No JSON is written:
# Codex takes a JSON decision of "ask" as a failed hook and runs the command
# (X6, Run Results check 3).
#
# Verdicts, merged as Claude Code merges hooks (block > ask > allow):
#   allow  exit 0, nothing on stdout or stderr. A note a guard writes with an
#          allow (the coarse-scan note, the environment-dump warning, a
#          merge-gate diagnostic) is dropped.
#   block  exit 2, the guard's reason on stderr.
#   ask    exit 2, the guard's reason and a line saying that the user has to
#          run the command: a Codex hook cannot ask. An ask with a remedy
#          (#1094) has a line with the remedy before that one.
# A missing core guard, input that cannot be read, a guard that ends without a
# verdict, or an error in this script exits 2 with a reason. No path exits 2
# with empty stderr: Codex does not block on that (X5).
#
# Guards, as the Windows dispatcher of Claude Code (bash-guard-dispatcher.ps1)
# runs them: dangerous-command-guard, bash-sensitive-read-guard and
# shell-env-secret-guard on every Bash call, merge-gate-guard when the command
# names gh. A tool call that is not Bash (apply_patch, an MCP tool) is allowed:
# it has no command string for the guards.
#
# Each core guard runs in this process: `&` gives it its own script scope, and
# its exit ends only the guard, as in the Claude dispatcher. The guard CLIs
# write their verdict with [Console]::Out and [Console]::Error, which are
# captured around each call. Codex starts this file with
# `pwsh -NoProfile -File`; one process start serves all four guards.
#
# Layout: the core guards sit in guards/ beside this file once installed
# (~/.codex/hooks/guards/); in the repository they are found three levels up,
# in core/guards/.

$ErrorActionPreference = 'Stop'

$AskNote = 'A Codex hook cannot ask for approval, so this command was blocked. If it is intended, the user has to run it in their own terminal.'
# Put before the remedy of an ask that has one (#1094).
$RemedyNote = 'To go on without the user, remove the concern and run the command again:'

function Send-Block {
    param([string]$Reason)
    if ([string]::IsNullOrWhiteSpace($Reason)) {
        $Reason = 'codex pre-tool-use: blocked without a reason (fail-closed)'
    }
    [Console]::Error.WriteLine($Reason)
    exit 2
}

# Invoke-CoreGuard <name> <cli args>: returns @{ Code; Err } for one core guard.
function Invoke-CoreGuard {
    param([string]$Path, [string[]]$CliArgs)
    $errWriter = [System.IO.StringWriter]::new()
    $outWriter = [System.IO.StringWriter]::new()
    $origErr = [Console]::Error
    $origOut = [Console]::Out
    $global:LASTEXITCODE = -1
    try {
        [Console]::SetError($errWriter)
        [Console]::SetOut($outWriter)
        $null = & $Path @CliArgs
    } finally {
        [Console]::SetError($origErr)
        [Console]::SetOut($origOut)
    }
    return @{ Code = $global:LASTEXITCODE; Err = $errWriter.ToString().Trim(); Out = $outWriter.ToString().Trim() }
}

try {
    $raw = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Send-Block 'codex pre-tool-use: no hook input on stdin, blocking (fail-closed)'
    }
    try {
        $json = $raw | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $json = $null
    }
    if ($json -isnot [System.Management.Automation.PSCustomObject]) {
        Send-Block 'codex pre-tool-use: hook input is not a JSON object, blocking (fail-closed)'
    }

    $toolName = $json.tool_name
    if ($toolName -is [string] -and $toolName -ne '' -and $toolName -cne 'Bash') {
        exit 0
    }

    $cmd = $null
    if ($json.tool_input -is [System.Management.Automation.PSCustomObject]) {
        $cmd = $json.tool_input.command
    }
    if ($cmd -isnot [string]) {
        Send-Block 'codex pre-tool-use: a Bash call without a tool_input.command string, blocking (fail-closed)'
    }
    $cwd = if ($json.cwd -is [string] -and $json.cwd) { $json.cwd } else { (Get-Location).Path }

    $guardDir = Join-Path $PSScriptRoot 'guards'
    if (-not (Test-Path -LiteralPath (Join-Path $guardDir 'dangerous-command-guard.ps1') -PathType Leaf)) {
        $guardDir = Join-Path $PSScriptRoot '..' '..' '..' 'core' 'guards'
    }

    $guards = [System.Collections.Generic.List[object]]::new()
    $guards.Add(@('dangerous-command-guard', @($cmd, $cwd)))
    $guards.Add(@('bash-sensitive-read-guard', @($cmd)))
    $guards.Add(@('shell-env-secret-guard', @($cmd)))
    if ($cmd -match '(?i)(^|[\s`(;&|])gh\s') {
        $guards.Add(@('merge-gate-guard', @($cmd)))
    }

    $blocks = [System.Collections.Generic.List[string]]::new()
    $asks = [System.Collections.Generic.List[string]]::new()
    $remedies = [System.Collections.Generic.List[string]]::new()
    foreach ($g in $guards) {
        $name = $g[0]
        $path = Join-Path $guardDir "$name.ps1"
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $blocks.Add("${name}: core guard missing (looked in $(Join-Path $PSScriptRoot 'guards')), blocking (fail-closed)")
            continue
        }
        try {
            $r = Invoke-CoreGuard -Path $path -CliArgs $g[1]
        } catch {
            $blocks.Add("${name}: the guard failed ($($_.Exception.Message)), blocking (fail-closed)")
            continue
        }
        switch ($r.Code) {
            0 { }
            2 { $blocks.Add($(if ($r.Err) { $r.Err } else { "${name}: blocked without a reason (fail-closed)" })) }
            3 {
                $asks.Add($(if ($r.Err) { $r.Err } else { "${name}: asks without a reason" }))
                # The remedy of an ask, on stdout (#1094).
                if ($r.Out) { $remedies.Add($r.Out) }
            }
            default {
                $tail = if ($r.Err) { ": $($r.Err)" } else { '' }
                $blocks.Add("${name}: ended with exit $($r.Code) and no verdict, blocking (fail-closed)$tail")
            }
        }
    }

    if ($blocks.Count -gt 0) {
        Send-Block ($blocks -join "`n")
    }
    if ($asks.Count -gt 0) {
        if ($remedies.Count -gt 0) {
            Send-Block ((@($asks) + "$RemedyNote $($remedies -join ' ')" + $AskNote) -join "`n")
        }
        Send-Block ((@($asks) + $AskNote) -join "`n")
    }
    exit 0
} catch {
    Send-Block "codex pre-tool-use: the entry failed ($($_.Exception.Message)), blocking (fail-closed)"
}
