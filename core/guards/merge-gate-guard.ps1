#Requires -Version 7.0

# merge-gate-guard.ps1 (core guard)
# Blocks gh pr merge commands when any PR check is not passing.
# Input: a shell command string; no hook payload.
# Verdict: allow or block (deny), with a reason (#1077). It never asks.
#
# Two ways to use this file:
#   Library: define Respond-Deny <reason> and Respond-Allow, dot-source this
#     file, then call Invoke-MergeGateGuard -CMD <command>. It ends in exactly
#     one of the two, and neither may return. The Claude Code entry
#     adapters/claude/hooks/merge-gate-guard.ps1 defines them to answer in
#     Claude Code's JSON.
#   CLI: pwsh -NoProfile -File merge-gate-guard.ps1 <command>
#     exit 0 allow, exit 2 block with a non-empty reason on stderr. Any other
#     end, a missing argument among them, becomes exit 2 with a reason. The
#     fail-open paths write their diagnostic to stderr and exit 0.
#
# Enforces the "ABSOLUTE CI GATE" rule from global/CLAUDE.md at the Bash
# tool boundary.
#
# Allow policy: every check must be in bucket "pass" or "skipping".
# Anything in bucket "fail", "pending", or "cancel" blocks the merge.
# The merge method (--squash, --merge, --rebase) is not checked here; the
# repository's merge settings decide it (#964).
#
# Fail policy: FAIL-OPEN on gh CLI errors. If gh is missing, unauthenticated,
# or the API call fails, the merge is allowed and a diagnostic is written
# to stderr. Server-side branch protection rules remain as authoritative.

function Write-Diag {
    param([string]$Message)
    [Console]::Error.WriteLine("merge-gate-guard: $Message")
}

# Invoke-MergeGateGuard -CMD <command>
# The verdict on <command>. Ends in Respond-Deny or Respond-Allow; does not
# return.
function Invoke-MergeGateGuard {
    param([string]$CMD)

    # Scope gate: only check 'gh pr merge' commands
    if ($CMD -notmatch 'gh\s+pr\s+merge') {
        Respond-Allow
    }

    # --- Extract PR number ---
    $prNum = $null

    # Try positional integer immediately after 'gh pr merge'
    $m = [regex]::Match($CMD, 'gh\s+pr\s+merge\s+(\d+)')
    if ($m.Success) { $prNum = $m.Groups[1].Value }

    # Try URL form
    if (-not $prNum) {
        $m = [regex]::Match($CMD, 'gh\s+pr\s+merge\s+https?://github\.com/[^/]+/[^/]+/pull/(\d+)')
        if ($m.Success) { $prNum = $m.Groups[1].Value }
    }

    # Try positional integer anywhere after 'gh pr merge' (handles flags before PR)
    if (-not $prNum) {
        $m = [regex]::Match($CMD, 'gh\s+pr\s+merge[^\d]*?(?:^|\s)(\d+)(?:\s|$)')
        if ($m.Success) { $prNum = $m.Groups[1].Value }
    }

    # No PR number found - likely interactive mode. Allow and let gh handle it.
    if (-not $prNum) {
        Write-Diag 'could not extract PR number from command, allowing'
        Respond-Allow
    }

    # --- Extract repo (-R / --repo) ---
    $repo = $null
    $m = [regex]::Match($CMD, "--repo[\s=]+[`"']?([^\s`"']+)")
    if ($m.Success) { $repo = $m.Groups[1].Value }

    if (-not $repo) {
        $m = [regex]::Match($CMD, "(?:^|\s)-R\s+[`"']?([^\s`"']+)")
        if ($m.Success) { $repo = $m.Groups[1].Value }
    }

    # --- Verify gh is available ---
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Diag 'gh CLI not installed, allowing merge (fail-open)'
        Respond-Allow
    }

    # --- Call gh pr checks (bounded by Start-Job/Wait-Job timeout) ---
    # Wall-clock budget for a single `gh pr checks` invocation. Mirrors the
    # Bash GH_CHECKS_TIMEOUT_SEC contract.
    $timeoutSec = if ($env:GH_CHECKS_TIMEOUT_SEC) { [int]$env:GH_CHECKS_TIMEOUT_SEC } else { 10 }

    $ghArgs = @('pr', 'checks', $prNum, '--json', 'bucket,name,state')
    if ($repo) { $ghArgs += @('-R', $repo) }

    $checksRaw = $null
    $ghExit = 0
    $timedOut = $false

    try {
        $job = Start-Job -ScriptBlock {
            param($ghArgs)
            $out = & gh @ghArgs 2>&1
            [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
        } -ArgumentList (,$ghArgs)

        if (Wait-Job $job -Timeout $timeoutSec) {
            $result = Receive-Job $job
            if ($result) {
                $checksRaw = $result.Output
                $ghExit = $result.ExitCode
            }
        } else {
            Stop-Job $job | Out-Null
            $timedOut = $true
        }
        Remove-Job $job -Force | Out-Null
    } catch {
        Write-Diag "gh invocation threw: $_"
        Respond-Allow
    }

    if ($timedOut) {
        Write-Diag "gh pr checks timed out after ${timeoutSec}s, allowing merge (fail-open)"
        Respond-Allow
    }

    if ($ghExit -ne 0) {
        Write-Diag "gh pr checks failed (exit $ghExit), allowing merge (fail-open): $checksRaw"
        Respond-Allow
    }

    # Empty result means no checks configured for this PR
    if (-not $checksRaw -or "$checksRaw".Trim() -eq '[]') {
        Write-Diag "no checks configured for PR #$prNum, allowing"
        Respond-Allow
    }

    # --- Parse non-passing checks ---
    try {
        $checks = $checksRaw | ConvertFrom-Json
    } catch {
        Write-Diag "ConvertFrom-Json failed, allowing merge (fail-open): $_"
        Respond-Allow
    }

    $nonPassing = @()
    foreach ($c in $checks) {
        if ($c.bucket -ne 'pass' -and $c.bucket -ne 'skipping') {
            $nonPassing += "$($c.name) [$($c.bucket)/$($c.state)]"
        }
    }

    if ($nonPassing.Count -gt 0) {
        $list = $nonPassing -join ', '
        Respond-Deny "Merge blocked by ABSOLUTE CI GATE: PR #$prNum has non-passing checks: $list. Wait for all checks to pass before merging — never rationalize a failure as unrelated, infrastructure, or pre-existing."
    }

    Respond-Allow
}

# CLI: run directly, not dot-sourced. A block always carries a reason on
# stderr: on Codex an exit code 2 with empty stderr does not block
# (docs/design/tool-neutral-layout.md, Run Results). An end without a verdict
# (a missing argument, an error) becomes a block with a reason.
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    function Respond-Deny {
        param([string]$Reason)
        if (-not $Reason) { $Reason = 'merge-gate-guard: blocked without a reason (fail-closed)' }
        [Console]::Error.WriteLine($Reason)
        exit 2
    }
    function Respond-Allow { exit 0 }

    if ($args.Count -lt 1) {
        Respond-Deny 'usage: merge-gate-guard.ps1 <command>; no command given, blocking (fail-closed)'
    }
    try {
        Invoke-MergeGateGuard -CMD ([string]$args[0])
    } catch {
        Respond-Deny "merge-gate-guard: the guard failed ($($_.Exception.Message)), blocking (fail-closed)"
    }
    Respond-Deny 'merge-gate-guard: the guard ended without a verdict, blocking (fail-closed)'
}
