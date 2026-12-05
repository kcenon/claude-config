#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'CommonHelpers.psm1') -WarningAction SilentlyContinue

# bash-guard-dispatcher.ps1
# Single entry point for every PreToolUse (Bash) guard.
# Hook Type: PreToolUse (Bash)
# Exit codes: 0 (always - the decision travels in the JSON payload)
#
# Second stage of the dispatcher since #1041: global/settings.windows.json
# sources bash-guard-dispatcher.sh into the hook's Git Bash process, and that
# first stage starts this script only for a call some guard rule could match.
# Run on its own, this script still decides every payload, as before.
#
# Why this exists: the Bash guards (15 before #964, 4 since) were each
# registered as their own hook command, so one Bash tool call spawned one
# `pwsh -NoProfile` process per guard. Cold
# process start dominates (~350ms each, measured) while the actual guard logic
# costs ~13ms. This dispatcher pays the process cost once, reads stdin once,
# imports CommonHelpers once, and invokes only the guards whose command family
# is present in the tool input.
#
# Guard contract (see any *-guard.ps1): each guard accepts an optional
# -HookInput parameter carrying the already-parsed payload and falls back to
# reading stdin when it is absent, so every guard still runs standalone.
# Guards are invoked with `&` (never dot-sourced) so their `exit` terminates
# only the guard, not this dispatcher.
#
# Routing is deliberately COARSER than each guard's own filter: the prefilter
# only skips a guard when its command family is definitely absent, and every
# guard re-applies its own precise filter. A prefilter that is too narrow would
# silently disable a guard; too wide merely costs a few milliseconds.

# Unparseable input is fail-CLOSED, matching the strictest guard this dispatcher
# replaces: dangerous-command-guard denies on exactly this condition. Allowing
# here would silently weaken that guarantee the moment the guards stop being
# registered individually. Read-HookInput already absorbs the transient Windows
# stdin race with a bounded retry, so reaching $null here means the payload is
# genuinely absent or malformed.
$json = Read-HookInput
if (-not $json) {
    New-HookDenyResponse -Reason 'bash-guard-dispatcher: failed to parse hook input - denying for safety (fail-closed)'
    exit 0
}

$cmd = ''
try { $cmd = [string]$json.tool_input.command } catch {}

# ──────────────────────────────────────────────────────────────
# Routing table
#   closed = $true  -> a crash in this guard DENIES the call (security /
#                      branch-policy gates must never fail silently open)
#   closed = $false -> a crash warns via additionalContext and allows
#                      (validators whose authoritative gate lives elsewhere,
#                      e.g. the commit-msg git hook or CI)
# ──────────────────────────────────────────────────────────────
$guards = [System.Collections.Generic.List[hashtable]]::new()

# Always-on: these have no command filter of their own.
# bash-sensitive-read-guard and shell-env-secret-guard are Windows-only (#964):
# macOS and Linux cover those reads with the Bash sandbox read-deny (files under
# the working directory and the home-anchored rules; see ENFORCEMENT.md), but the
# sandbox does not run on Windows, so the guards stay here.
$guards.Add(@{ name = 'dangerous-command-guard';   closed = $true  })
$guards.Add(@{ name = 'bash-sensitive-read-guard'; closed = $true  })
$guards.Add(@{ name = 'shell-env-secret-guard';    closed = $true  })

# gh family.
if ($cmd -match '(?i)(^|[\s`(;&|])gh\s') {
    $guards.Add(@{ name = 'merge-gate-guard';     closed = $false })
}

# ──────────────────────────────────────────────────────────────
# Execution and decision merge
#   deny > ask > allow, the precedence Claude Code itself applies across
#   PreToolUse hooks. Any deny (including a fail-closed guard crash) wins;
#   otherwise any ask becomes one ask whose reason joins every guard's
#   reason, so the user sees all of them in the permission prompt. In the
#   opt-in resolve mode under auto mode (#1094) the allow is left out: no
#   decision, so that the auto mode classifier judges the call.
# ──────────────────────────────────────────────────────────────
$denies   = [System.Collections.Generic.List[string]]::new()
$asks     = [System.Collections.Generic.List[string]]::new()
$contexts = [System.Collections.Generic.List[string]]::new()
$budgetMs = 25000
$sw       = [System.Diagnostics.Stopwatch]::StartNew()

foreach ($g in $guards) {
    if ($sw.ElapsedMilliseconds -gt $budgetMs) {
        # Never truncate silently: say which guards did not run.
        $contexts.Add("bash-guard-dispatcher: time budget exhausted, skipped $($g.name)")
        continue
    }

    $path = Join-Path $PSScriptRoot "$($g.name).ps1"
    if (-not (Test-Path $path)) {
        if ($g.closed) { $denies.Add("[$($g.name)] guard script missing: $path") }
        else           { $contexts.Add("[$($g.name)] guard script missing (fail-open)") }
        continue
    }

    try {
        $raw = & $path -HookInput $json
        if (-not $raw) { continue }

        # A guard may emit incidental lines; the response is the last one.
        $lastLine = ($raw | Where-Object { $_ } | Select-Object -Last 1)
        if (-not $lastLine) { continue }

        $r = ($lastLine | ConvertFrom-Json).hookSpecificOutput
        switch ($r.permissionDecision) {
            'deny' { $denies.Add("[$($g.name)] $($r.permissionDecisionReason)") }
            'ask'  { $asks.Add("[$($g.name)] $($r.permissionDecisionReason)") }
        }
        if ($r.additionalContext) { $contexts.Add([string]$r.additionalContext) }
    }
    catch {
        if ($g.closed) {
            $denies.Add("[$($g.name)] guard failed (fail-closed): $($_.Exception.Message)")
        } else {
            $contexts.Add("[$($g.name)] guard failed (fail-open): $($_.Exception.Message)")
        }
    }
}

if ($denies.Count -gt 0) {
    New-HookDenyResponse -Reason ($denies -join "`n")
} elseif ($asks.Count -gt 0) {
    New-HookAskResponse -Reason ($asks -join "`n") -AdditionalContext ($contexts -join "`n")
} elseif (Test-GuardDefersToClassifier -HookInput $json) {
    # Resolve mode under auto mode (#1094): no decision, so that the auto mode
    # classifier judges the call; an allow would skip it. A guard in that mode
    # answers its own asks with a deny or with no decision, never with allow.
    New-HookNoDecisionResponse -AdditionalContext ($contexts -join "`n")
} else {
    New-HookAllowResponse -AdditionalContext ($contexts -join "`n")
}
exit 0
