#Requires -Version 7.0

# shell-env-secret-guard.ps1 (core guard)
# Blocks Bash commands that would print or dump secret-bearing environment
# variables into the transcript.
# Input: a shell command string; no hook payload.
# Verdict: allow or block (deny), with a reason; an allow may carry a warning
# (#1077). It never asks.
#
# Two ways to use this file:
#   Library: define Respond-Deny <reason>, Respond-AllowWithContext <warning>
#     and Respond-Allow, dot-source this file, then call
#     Invoke-ShellEnvSecretGuard -CMD <command>. It ends in exactly one of the
#     three, and none may return. The Claude Code entry
#     adapters/claude/hooks/shell-env-secret-guard.ps1 defines them to answer
#     in Claude Code's JSON and to write the decision log.
#   CLI: pwsh -NoProfile -File shell-env-secret-guard.ps1 <command>
#     exit 0 allow (a warning, if any, on stdout), exit 2 block with a
#     non-empty reason on stderr. Any other end, a missing argument among
#     them, becomes exit 2 with a reason. The CLI writes no decision log.
#
# Windows-only since #964: macOS and Linux rely on the Bash sandbox there, so
# the bash twin was removed; Windows has no OS sandbox, so this guard stays and
# the Windows Bash dispatcher runs it.
#
# Rationale: Codex scrubs *KEY*/*SECRET*/*TOKEN*/AWS_* env vars from the child
# process via config.toml [shell_environment_policy].exclude. A Claude hook
# runs out-of-process and cannot mutate the Bash child's env, so the achievable
# analog is to DENY commands that leak a named secret var (echo/printf/printenv
# $SECRET) and WARN on bare env dumps. Deliberately narrow to avoid breaking
# legitimate tooling (e.g. `gh api`, which uses GH_TOKEN internally, not via
# $-expansion).
#
# Matching is CASE-SENSITIVE (-cmatch) and segment-aware: the secret keyword
# must be an underscore-delimited segment / suffix of an UPPER_SNAKE var name,
# so API_KEY / AWS_SECRET_ACCESS_KEY / GITHUB_TOKEN match, while TOKENIZER /
# KEYBOARD / monkey do not.

# Secret keyword as an underscore-delimited segment/suffix of an UPPER_SNAKE
# var name. The optional '([A-Z0-9_]*_)?' eats leading segments; the trailing
# '([^A-Z0-9]|$)' is the right boundary so TOKEN in TOKENIZER does not match.
$secretSeg = '([A-Z0-9_]*_)?(KEY|KEYS|SECRET|SECRETS|TOKEN|TOKENS|PASSWORD|PASSWD|PASSPHRASE|CREDENTIAL|CREDENTIALS)([^A-Z0-9]|$)'

# Invoke-ShellEnvSecretGuard -CMD <command>
# The verdict on <command>. Ends in one of the three verdict functions; does
# not return. The verdict functions read $CMD.
function Invoke-ShellEnvSecretGuard {
    param([string]$CMD)

    # DENY 1: echo/printf expanding a secret var ($SECRET or ${SECRET}).
    if ($CMD -cmatch ('(echo|printf)[^|;&]*[$]\{?' + $secretSeg)) {
        $reason = 'shell-env-secret-guard: refusing to print a secret-bearing env var. Do not echo secret values into the transcript; use the secret directly in the consuming command, or let the user run it.'
        Respond-Deny $reason
    }

    # DENY 2: printenv NAME where NAME is a secret var (no $ prefix for printenv).
    if ($CMD -cmatch ('printenv\s+\{?' + $secretSeg)) {
        $reason = 'shell-env-secret-guard: refusing to printenv a secret-bearing env var into the transcript.'
        Respond-Deny $reason
    }

    # WARN: bare env dump that exposes ALL env vars (secrets included). Allowed
    # (legitimate for debugging) but flagged so the model narrows it.
    if ($CMD -cmatch '(^|[;&|]\s*)(env|printenv|set|export\s+-p|declare\s+-p|compgen\s+-v)\s*($|[;&|])') {
        $reason = 'shell-env-secret-guard: this dumps the full environment (secrets included) into the transcript. Narrow to the specific non-secret var you need.'
        Respond-AllowWithContext $reason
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
        if (-not $Reason) { $Reason = 'shell-env-secret-guard: blocked without a reason (fail-closed)' }
        [Console]::Error.WriteLine($Reason)
        exit 2
    }
    function Respond-AllowWithContext {
        param([string]$Reason)
        if ($Reason) { [Console]::Out.WriteLine($Reason) }
        exit 0
    }
    function Respond-Allow { exit 0 }

    if ($args.Count -lt 1) {
        Respond-Deny 'usage: shell-env-secret-guard.ps1 <command>; no command given, blocking (fail-closed)'
    }
    try {
        Invoke-ShellEnvSecretGuard -CMD ([string]$args[0])
    } catch {
        Respond-Deny "shell-env-secret-guard: the guard failed ($($_.Exception.Message)), blocking (fail-closed)"
    }
    Respond-Deny 'shell-env-secret-guard: the guard ended without a verdict, blocking (fail-closed)'
}
