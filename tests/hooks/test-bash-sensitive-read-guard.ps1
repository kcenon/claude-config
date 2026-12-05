#!/usr/bin/env pwsh
#Requires -Version 7.0
# Test suite for bash-sensitive-read-guard.ps1
# Run: pwsh tests/hooks/test-bash-sensitive-read-guard.ps1
#
# Port of the Bash suite plus PowerShell parity regressions (72 assertions, and
# one more that puts every denied command to the dispatcher's first stage). The
# .ps1 guard is a whole-command regex approximation of the tokenizer-based .sh
# guard, so a handful of bash cases legitimately diverge. Every ported case was
# probed against the actual .ps1 guard first; matches are asserted plainly,
# divergences are asserted at the ACTUAL .ps1 decision with a comment explaining
# why (never forced into agreement). Remaining approximation artifacts are
# documented inline.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
$script:HookPath = Join-Path $script:RepoRoot 'adapters' 'claude' 'hooks' 'bash-sensitive-read-guard.ps1'
$script:Passed = 0
$script:Failed = 0
$script:Errors = [System.Collections.Generic.List[string]]::new()
# Every payload this suite expects a deny for, with its label. On Windows a
# command reaches this guard only if the first stage of the Bash dispatcher
# sends it on, so the list is put to bash-guard-dispatcher.sh at the end (#1041).
$script:Denied = [System.Collections.Generic.List[object]]::new()

# Build the hook JSON payload with ConvertTo-Json so commands containing quotes
# and backslashes (echo "do not commit .env", find / -name .env -exec cat {} \;)
# are escaped correctly instead of being hand-concatenated.
function New-BashPayload {
    param([string]$Command)
    return (@{ tool_name = 'Bash'; tool_input = @{ command = $Command } } | ConvertTo-Json -Compress -Depth 5)
}

function Assert-Deny {
    param([string]$InputJson, [string]$Label)
    $script:Denied.Add(@($InputJson, $Label))
    $result = $InputJson | & pwsh -NoProfile -File $script:HookPath 2>$null
    if ($result -match '"deny"') {
        $script:Passed++
        Write-Host "  PASS: $Label" -ForegroundColor Green
    } else {
        $script:Failed++
        $script:Errors.Add("FAIL: $Label - expected deny, got: $result")
        Write-Host "  FAIL: $Label" -ForegroundColor Red
    }
}

function Assert-Allow {
    param([string]$InputJson, [string]$Label)
    $result = $InputJson | & pwsh -NoProfile -File $script:HookPath 2>$null
    if ($result -match '"allow"' -or [string]::IsNullOrEmpty($result)) {
        $script:Passed++
        Write-Host "  PASS: $Label" -ForegroundColor Green
    } else {
        $script:Failed++
        $script:Errors.Add("FAIL: $Label - expected allow, got: $result")
        Write-Host "  FAIL: $Label" -ForegroundColor Red
    }
}

Write-Host '=== bash-sensitive-read-guard.ps1 tests ==='
Write-Host ''

Write-Host '[Fail-open on missing input]'
Assert-Allow -InputJson (New-BashPayload '') -Label 'Empty command -> allow (fail-open; dangerous-command-guard owns parse-failure)'

Write-Host ''
Write-Host '[deny - direct read of sensitive paths]'
Assert-Deny -InputJson (New-BashPayload 'cat .env') -Label 'cat .env'
Assert-Deny -InputJson (New-BashPayload 'cat ./config/.env.production') -Label 'nested .env.production'
Assert-Deny -InputJson (New-BashPayload 'head -n 5 .env') -Label 'head .env'
Assert-Deny -InputJson (New-BashPayload 'tail -f .env.local') -Label 'tail .env.local'
Assert-Deny -InputJson (New-BashPayload 'grep AWS_SECRET .env') -Label 'grep .env'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.ssh/id_rsa') -Label 'cat ~/.ssh/id_rsa'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.ssh/my_key_ed25519') -Label 'ssh ed25519 key'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.aws/credentials') -Label 'AWS credentials file'
# gh keeps hosts.yml in ~/.config/gh/ on POSIX and in %AppData%\GitHub CLI\ on
# Windows; the AWS caches hold SSO and STS session credentials (#982).
Assert-Deny -InputJson (New-BashPayload 'cat ~/.config/gh/hosts.yml') -Label 'gh hosts.yml, POSIX path'
Assert-Deny -InputJson (New-BashPayload 'cat "$APPDATA/GitHub CLI/hosts.yml"') -Label 'gh hosts.yml, Windows path'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.aws/sso/cache/a.json') -Label 'AWS SSO cache'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.aws/cli/cache/a.json') -Label 'AWS CLI cache'
Assert-Deny -InputJson (New-BashPayload 'cat /etc/shadow') -Label '/etc/shadow'
# `config/credentials/` supplies the leading slash the .ps1 arm requires, so this
# absolute-form directory case denies on both channels.
Assert-Deny -InputJson (New-BashPayload 'cat config/credentials/aws.json') -Label 'credentials/ directory'
Assert-Deny -InputJson (New-BashPayload 'cat certs/server.pem') -Label '*.pem extension'
Assert-Deny -InputJson (New-BashPayload 'cat keys/private.key') -Label '*.key extension'

Write-Host ''
Write-Host '[deny - case-insensitive variants (macOS/Windows bypass guard)]'
Assert-Deny -InputJson (New-BashPayload 'cat .ENV') -Label 'uppercase .ENV'
Assert-Deny -InputJson (New-BashPayload 'cat ./config/.Env.Production') -Label 'mixed-case .Env.Production'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.NETRC') -Label 'uppercase .NETRC'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.AWS/credentials') -Label 'uppercase .AWS directory'
Assert-Deny -InputJson (New-BashPayload 'cat ~/.SSH/ID_RSA') -Label 'uppercase .SSH/ID_RSA'

Write-Host ''
Write-Host '[deny - wrapper bypasses]'
Assert-Deny -InputJson (New-BashPayload 'sudo cat /etc/shadow') -Label 'sudo wrapper'
Assert-Deny -InputJson (New-BashPayload 'env DEBUG=1 cat .env') -Label 'env wrapper'
Assert-Deny -InputJson (New-BashPayload 'nice cat .env') -Label 'nice wrapper'

Write-Host ''
Write-Host '[deny - chained commands]'
Assert-Deny -InputJson (New-BashPayload 'echo start && cat .env') -Label '&& chain'
Assert-Deny -InputJson (New-BashPayload 'cat README.md; cat .env') -Label '; chain'
Assert-Deny -InputJson (New-BashPayload 'true | cat .env') -Label 'pipe receiver'

Write-Host ''
Write-Host '[deny - find -exec cat]'
Assert-Deny -InputJson (New-BashPayload 'find / -name .env -exec cat {} \;') -Label 'find -exec cat sensitive'

Write-Host ''
Write-Host '[allow - non-sensitive reads]'
Assert-Allow -InputJson (New-BashPayload 'cat README.md') -Label 'README.md'
Assert-Allow -InputJson (New-BashPayload 'cat src/main.py') -Label 'src/main.py'
Assert-Allow -InputJson (New-BashPayload 'cat package.json') -Label 'package.json'
Assert-Allow -InputJson (New-BashPayload 'head -n 10 docs/guide.md') -Label 'docs/guide.md'
Assert-Allow -InputJson (New-BashPayload 'grep TODO src/') -Label 'grep TODO in src/'
Assert-Allow -InputJson (New-BashPayload 'find . -name "*.md"') -Label 'find non-sensitive'
Assert-Allow -InputJson (New-BashPayload 'cat credentials.md') -Label 'credentials.md (bare-name boundary precision)'
Assert-Allow -InputJson (New-BashPayload 'cat hosts.yml') -Label 'bare hosts.yml (only the gh directory is sensitive, #982)'
Assert-Allow -InputJson (New-BashPayload 'cat inventory/hosts.yml') -Label 'hosts.yml in another directory (#982)'
Assert-Allow -InputJson (New-BashPayload 'cat /etc/hosts') -Label '/etc/hosts (#982)'

Write-Host ''
Write-Host '[allow - sensitive token inside non-read context]'
Assert-Allow -InputJson (New-BashPayload 'echo "do not commit .env"') -Label 'echo about .env (not a read)'
# APPROXIMATION ARTIFACT: bash allows `echo cat .env` (echo, not a read), but the
# .ps1 read-tool-prefix regex `\b(cat|head|...)\b` matches the `cat` token mid-
# string and denies. Over-denial of a whole-command regex; fail-safe, not a
# security gap. Asserted at the actual .ps1 decision.
Assert-Deny -InputJson (New-BashPayload 'echo cat .env') -Label 'echo cat .env (echo, not cat) [approximation artifact -> deny]'
Assert-Allow -InputJson (New-BashPayload 'git status') -Label 'git status'
Assert-Allow -InputJson (New-BashPayload 'ls -la') -Label 'ls -la'

Write-Host ''
Write-Host '[allow - env file templates (issue #866, file-channel parity)]'
Assert-Allow -InputJson (New-BashPayload 'cat .env.example') -Label 'cat .env.example'
Assert-Allow -InputJson (New-BashPayload 'cat /app/.env.sample') -Label 'cat /app/.env.sample (path-prefixed form)'
Assert-Allow -InputJson (New-BashPayload 'cat .env.template') -Label 'cat .env.template'
Assert-Allow -InputJson (New-BashPayload 'cat .env.example.local') -Label 'cat .env.example.local (suffixed example)'
Assert-Allow -InputJson (New-BashPayload 'grep API_URL .env.example') -Label 'grep in .env.example'

Write-Host ''
Write-Host '[deny - template allow-list must not widen the bypass surface (#866)]'
Assert-Deny -InputJson (New-BashPayload 'cat .env.*') -Label 'glob .env.* (not an allow-list entry)'
Assert-Deny -InputJson (New-BashPayload 'cat .env.example*') -Label 'glob .env.example* (no dot before wildcard)'
Assert-Deny -InputJson (New-BashPayload 'cat .env.examplexyz') -Label '.env.examplexyz (not .env.example)'
Assert-Deny -InputJson (New-BashPayload 'cat .env.sample.local') -Label '.env.sample.local (no suffix arm for sample)'
# A prefix before the env token is not a recognised dotfile template (#868).
Assert-Deny -InputJson (New-BashPayload 'cat prod.env.example') -Label 'prod.env.example hybrid'
Assert-Deny -InputJson (New-BashPayload 'cat staging.env.sample') -Label 'staging.env.sample hybrid'
# Masking a recognised template must not hide its sensitive parent directory.
Assert-Deny -InputJson (New-BashPayload 'cat secrets/.env.example') -Label 'template under relative secrets/ denied'
Assert-Deny -InputJson (New-BashPayload 'cat .env.example && cat .env') -Label 'template does not launder a chained .env read'

Write-Host ''
Write-Host '[deny - unexpanded glob bracketing the env token (issue #867)]'
Assert-Deny -InputJson (New-BashPayload 'cat *.env*') -Label 'double-wildcard env glob (the reported bypass)'
Assert-Deny -InputJson (New-BashPayload 'cat .env*') -Label 'trailing glob after .env'
Assert-Deny -InputJson (New-BashPayload 'cat *.env') -Label 'leading glob before .env'
Assert-Deny -InputJson (New-BashPayload 'cat .env?') -Label 'single-char glob after .env'
Assert-Deny -InputJson (New-BashPayload 'grep SECRET *.env*') -Label 'grep double-wildcard env glob'
Assert-Deny -InputJson (New-BashPayload 'head config/*.env*') -Label 'path-prefixed double-wildcard env glob'

Write-Host ''
Write-Host '[allow - env-mentioning globs that cannot expand to a .env file (#867 precision)]'
Assert-Allow -InputJson (New-BashPayload 'cat env*') -Label 'env* -- no leading dot, not the .env class'
Assert-Allow -InputJson (New-BashPayload 'cat *.md') -Label 'wildcard over markdown'
Assert-Allow -InputJson (New-BashPayload 'cat environment.txt') -Label 'environment.txt -- env substring, no wildcard, no .env'

Write-Host ''
Write-Host '[skipped - symlink to sensitive (Red Team Vector F): no .ps1 analogue]'
# The bash suite plants a real `.env`, symlinks `safe.txt` -> it, and expects
# `cat safe.txt` to deny because the .sh guard's resolve_path follows the link
# through realpath. The .ps1 read guard is a whole-command regex scanner with no
# filesystem resolution: it only sees the literal token `safe.txt`, which
# carries no sensitive pattern, so it cannot reproduce this case. Skipped rather
# than asserted at a misleading allow. Filesystem-resolving symlink coverage is
# a read-guard capability gap, not exercisable by this regex guard.

Write-Host ''
Write-Host '[edge - cp source side]'
Assert-Deny -InputJson (New-BashPayload 'cp .env /tmp/exfil') -Label 'cp .env (source side denied)'
Assert-Allow -InputJson (New-BashPayload 'cp README.md /tmp/copy.md') -Label 'cp README.md (non-sensitive source)'

Write-Host ''
Write-Host '[deny - relative sensitive directories and bare credential filenames (issue #878)]'
Assert-Deny -InputJson (New-BashPayload 'cat secrets/db.yml') -Label 'relative secrets/'
Assert-Deny -InputJson (New-BashPayload 'cat credentials/aws.json') -Label 'relative credentials/'
Assert-Deny -InputJson (New-BashPayload 'cat passwords/list.txt') -Label 'relative passwords/'
Assert-Deny -InputJson (New-BashPayload 'find . -name id_rsa') -Label 'find -name id_rsa (bare credential filename)'
Assert-Deny -InputJson (New-BashPayload 'cat credentials') -Label 'bare credentials filename'

Write-Host ''
Write-Host '[First stage of the Bash dispatcher sends every denied command on (#1041)]'
# One bash process reads all denied payloads and prints the number of each one
# bash-guard-dispatcher.sh would have answered itself. The snippet goes through
# a file so that no quoting has to survive the trip from PowerShell to bash.
$hookBash = $null
if ($IsWindows) {
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) {
        $dir = Split-Path -Parent $git.Source
        foreach ($up in 1..3) {
            $dir = Split-Path -Parent $dir
            if (-not $dir) { break }
            foreach ($rel in 'bin\bash.exe', 'usr\bin\bash.exe') {
                $candidate = Join-Path $dir $rel
                if (-not $hookBash -and (Test-Path -LiteralPath $candidate)) { $hookBash = $candidate }
            }
        }
    }
}
if (-not $hookBash) {
    $found = Get-Command bash -ErrorAction SilentlyContinue
    if ($found) { $hookBash = $found.Source }
}
if (-not $hookBash) {
    Write-Host '  SKIP: no bash found; the Bash tool does not run on such a machine either'
} else {
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("bsr-first-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $listFile = Join-Path $work 'denied.jsonl'
    $snippetFile = Join-Path $work 'first-stage.sh'
    [System.IO.File]::WriteAllText($listFile, (($script:Denied | ForEach-Object { $_[0] }) -join "`n") + "`n")
    $snippet = @(
        'BGD_LIB_ONLY=1 . "$1"'
        'n=0'
        'while IFS= read -r l || [ -n "$l" ]; do'
        '    n=$((n + 1))'
        '    bgd_needs_guards "$l" || echo "$n"'
        'done < "$2"'
    ) -join "`n"
    [System.IO.File]::WriteAllText($snippetFile, $snippet + "`n")
    $stage = (Join-Path $script:RepoRoot 'adapters' 'claude' 'hooks' 'bash-guard-dispatcher.sh') -replace '\\', '/'
    $skipped = @(& $hookBash ($snippetFile -replace '\\', '/') $stage ($listFile -replace '\\', '/') 2>$null | Where-Object { $_ -match '^\d+$' })
    $ran = ($LASTEXITCODE -eq 0)
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    if ($ran -and $skipped.Count -eq 0 -and $script:Denied.Count -gt 0) {
        $script:Passed++
        Write-Host "  PASS: all $($script:Denied.Count) denied commands reach the guards" -ForegroundColor Green
    } elseif (-not $ran) {
        $script:Failed++
        $script:Errors.Add('FAIL: the first-stage check did not run')
        Write-Host '  FAIL: the first-stage check did not run' -ForegroundColor Red
    } else {
        foreach ($n in $skipped) {
            $label = $script:Denied[[int]$n - 1][1]
            $script:Failed++
            $script:Errors.Add("FAIL: bash-guard-dispatcher.sh keeps this from the guards: $label")
            Write-Host "  FAIL: first stage skips: $label" -ForegroundColor Red
        }
    }
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Errors.Count -gt 0) {
    Write-Host ''
    foreach ($err in $script:Errors) {
        Write-Host "  $err"
    }
    exit 1
}
exit 0
