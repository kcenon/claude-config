#Requires -Version 7.0

# bash-sensitive-read-guard.ps1 (core guard)
# Blocks reading sensitive files via the Bash tool channel on Windows.
# Input: a shell command string; no hook payload.
# Verdict: allow or block (deny), with a reason (#1077). It never asks.
#
# Two ways to use this file:
#   Library: define Respond-Deny <reason> and Respond-Allow, dot-source this
#     file, then call Invoke-BashSensitiveReadGuard -cmd <command>. It ends in
#     exactly one of the two, and neither may return. The Claude Code entry
#     adapters/claude/hooks/bash-sensitive-read-guard.ps1 defines them to
#     answer in Claude Code's JSON.
#   CLI: pwsh -NoProfile -File bash-sensitive-read-guard.ps1 <command>
#     exit 0 allow, exit 2 block with a non-empty reason on stderr. Any other
#     end, a missing argument among them, becomes exit 2 with a reason.
#
# Windows-only since #964. On macOS and Linux the bash twin
# (bash-sensitive-read-guard.sh) was removed in favor of the Bash sandbox
# read-deny. That deny covers files under the working directory and the
# home-anchored rules in permissions.deny, not every read outside the working
# directory; see "Secrets outside the working directory" in ENFORCEMENT.md.
# Windows has no OS sandbox, so this guard stays and the Windows Bash dispatcher
# runs it. References below to "the .sh guard" describe the removed twin this
# file was ported from.
#
# This script is a regex-driven approximation of the bash tokenizer-based
# sibling. The full sub-command splitter from lib/tokenize-shell.sh is
# intentionally not ported because (a) the Bash tool on Windows always
# arrives with a string command identical to its POSIX form, and (b) the
# sensitive-path patterns are themselves anchored enough that a
# whitespace-aware scan catches the documented attack classes.

# Sensitive-path regex set. Mirrors the deny patterns in
# bash-sensitive-read-guard.sh (case-insensitive where applicable).
$sensitivePatterns = @(
    # `*` and `?` join the boundary classes so an unexpanded glob bracketing
    # the token -- `cat *.env*`, `cat *.env`, `cat *.env.local` -- is treated
    # like a separator and denied, matching the .sh guard's de-glob check
    # (issue #867). The shell has not expanded the pattern yet, so a wildcard
    # touching `.env` can only widen to real env files.
    '(^|[\s/\\*?])\.env([\s.''"*?]|$)',
    '(^|[\s/\\*?])\.env\.[A-Za-z0-9_-]+',
    # Suffix/template hybrids such as prod.env.example are sensitive env files,
    # not recognised templates. The file guards and plugin deny the same class
    # explicitly; only dotfile-prefix .env.example names are masked below.
    '(^|[\s/\\])[^/\s''";|&]+\.env\.[^/\s''";|&]+',
    '(^|[\s/\\])\.ssh[/\\](id_[A-Za-z0-9_-]+|[A-Za-z0-9_-]+_(?:rsa|dsa|ecdsa|ed25519))',
    '(^|[\s/\\])\.aws[/\\](credentials|config)',
    '(^|[\s/\\])\.gnupg([/\\]|$)',
    '(^|[\s/\\])\.netrc(\s|$)',
    '(^|[\s/\\])\.npmrc(\s|$)',
    '(^|[\s/\\])\.pypirc(\s|$)',
    '(^|[\s/\\])\.dockerconfigjson(\s|$)',
    '(^|[\s/\\])\.docker[/\\]config\.json',
    '(^|[\s/\\])\.kube[/\\]config(\s|$)',
    # The .sh guard never had these two (#982). This guard is the only Bash-channel
    # control on Windows, where gh keeps its token file in %AppData%\GitHub CLI\
    # rather than ~/.config/gh/. Only those directories count: hosts.yml is a
    # common name elsewhere, for example in an Ansible inventory.
    '(^|[\s/\\''">=])(?:gh|GitHub CLI)[/\\]hosts\.yml',
    '(^|[\s/\\])\.aws[/\\](?:sso|cli)[/\\]cache',
    '\.(?:pem|key|p12|pfx|crt|cer)([\s''"]|$)',
    # Accept a command/path boundary before all three sensitive-directory
    # tokens so relative paths (`cat secrets/db.yml`) deny just like absolute
    # paths. This mirrors the write guard's boundary class (issue #878).
    '(^|[\s/\\''">=])(secrets|credentials|passwords)[/\\]',
    # Bare credential filenames need an explicit trailing shell delimiter
    # rather than `\b`: a word boundary would also match `credentials.md`.
    '(^|[\s/\\''">=])(id_(?:rsa|dsa|ecdsa|ed25519)|credentials)(?=[\s''";|&<>)]|$)',
    '\bpassword\b',
    '/etc/(shadow|sudoers)\b',
    '/etc/ssh/ssh_host_[A-Za-z0-9_]+_key\b'
)

# Read-tool prefix the regex below requires before the sensitive token.
# This keeps `echo "this references .env"` as allow while denying `cat .env`.
$readToolPrefix = '\b(cat|head|tail|less|more|bat|view|grep|egrep|fgrep|rg|find|tar|xxd|od|strings|hexdump|cp|mv|rsync|scp|install|sudo\s+cat|sudo\s+head|sudo\s+tail)\b'

# Env-file templates (.env.example, .env.example.*, .env.sample, .env.template)
# are committed on purpose and never carry real secrets; sensitive-file-guard.ps1
# allowed the same four names on the file channel until #964 replaced it with
# permissions.deny, so denying them here was a cross-channel divergence
# (issue #866).
#
# This guard matches patterns against the whole command string rather than
# against extracted paths, so a plain "allow and exit" would also let
# `cat .env.example && cat .env` through. Mask the template mentions out of a
# scanning copy instead: the template token stops matching while every other
# sensitive token in the same command still does. The placeholder is
# deliberately dot-free and slash-free so it cannot match any pattern above.
$envTemplateMention = '(?i)(^|[\s/\\])\.env\.(?:example(?:\.[^\s''";|&]*)?|sample|template)(?=[\s''";|&]|$)'

# Invoke-BashSensitiveReadGuard -cmd <command>
# The verdict on <command>. Ends in Respond-Deny or Respond-Allow; does not
# return.
function Invoke-BashSensitiveReadGuard {
    param([string]$cmd)

    $scanCmd = [regex]::Replace($cmd, $envTemplateMention, '${1}env_template_placeholder')

    foreach ($pattern in $sensitivePatterns) {
        $combined = "$readToolPrefix.*$pattern"
        if ($scanCmd -match $combined) {
            $reason = "Bash read of sensitive file blocked: matched pattern $pattern"
            Respond-Deny $reason
        }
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
        if (-not $Reason) { $Reason = 'bash-sensitive-read-guard: blocked without a reason (fail-closed)' }
        [Console]::Error.WriteLine($Reason)
        exit 2
    }
    function Respond-Allow { exit 0 }

    if ($args.Count -lt 1) {
        Respond-Deny 'usage: bash-sensitive-read-guard.ps1 <command>; no command given, blocking (fail-closed)'
    }
    try {
        Invoke-BashSensitiveReadGuard -cmd ([string]$args[0])
    } catch {
        Respond-Deny "bash-sensitive-read-guard: the guard failed ($($_.Exception.Message)), blocking (fail-closed)"
    }
    Respond-Deny 'bash-sensitive-read-guard: the guard ended without a verdict, blocking (fail-closed)'
}
