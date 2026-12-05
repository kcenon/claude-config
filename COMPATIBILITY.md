# Compatibility Guide

This document maps common_harness versions to their minimum Claude Code requirements, lists feature dependencies, and documents known issues.

---

## Minimum Requirements

| common_harness | Min Claude Code | Key Features Introduced |
|:---:|:---:|---|
| **1.6.0** | **2.2.0+** | Agent Teams (TeamCreate guard), batch processing, version-check hook, `/harness` skill |
| **1.5.0** | **2.1.0+** | Skills format (`.claude/skills/`), Agent Teams env var, 8 new hook types, worktree hooks, `teammateMode` |
| **1.4.0** | **2.0.0+** | Import syntax (`@path/to/file`), recursive imports |
| **1.3.0** | **2.0.0+** | Slash commands (`.claude/commands/`), `UserPromptSubmit` / `Stop` hook events |
| **1.2.0** | **1.0.0+** | Basic hooks (`PreToolUse`, `SessionStart`, `SessionEnd`), `settings.json` permissions |
| **1.1.0** | **1.0.0+** | Rules (`.claude/rules/`), commands, agents, MCP configuration |
| **1.0.0** | **1.0.0+** | Initial CLAUDE.md, basic settings |

> **Note**: Minimum versions are estimates based on when Claude Code introduced the underlying features. Check the [Claude Code changelog](https://code.claude.com/docs/en/changelog) for exact feature availability.

---

## Feature Dependencies

### Hook Event Types

Each hook event type requires a Claude Code version that supports it. If your Claude Code version does not recognize an event type, the hook is silently ignored.

| Hook Event | Used By | Purpose |
|---|---|---|
| `PreToolUse` | dangerous-command-guard, merge-gate-guard (`Bash`); memory-write-guard (`Edit\|Write`) | Deny or ask before destructive operations; gate merges on CI; validate shared-memory writes |
| `PostToolUse` | memory-access-logger (`Read`) | Log reads of shared-memory files (path only) |
| `SessionStart` | memory-integrity-check | Print a short memory-sync health summary |
| `SessionEnd` | prune-permission-rules | Prune `permissions.allow` entries that can never match again |

> This table lists only the events **this config wires**. #964 cut the set to 10 registrations and #1023 to these 6. The `PostToolUseFailure`, `Stop`, `UserPromptSubmit`, `SubagentStart`, `SubagentStop`, `PreCompact`, `TaskCreated`, `TaskCompleted`, `ConfigChange`, `CwdChanged`, `InstructionsLoaded` and `TeammateIdle` events (#964) and the `WorktreeCreate`, `WorktreeRemove` and `PermissionDenied` events (#1023) are no longer wired. The full official catalog is larger (~30 events as of 2026-05; see `code.claude.com/docs/en/hooks`). Unwired official events are not defects -- see `docs/official-spec-rereview-2026-05-29.md`.

### Settings Features

| Feature | Setting Key | Min Version (est.) |
|---|---|---|
| Skills | `.claude/skills/` directory with `SKILL.md` | 2.1.0+ |
| Agent Teams | `env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` | 2.1.0+ |
| Teammate mode | `teammateMode` | 2.1.0+ |
| Effort level | `effortLevel` | 2.0.0+ |
| Output style | `outputStyle` | 2.0.0+ |
| Always thinking | `alwaysThinkingEnabled` | 2.0.0+ |
| Status line | `statusLine` | 2.1.0+ |
| Spinner verbs | `spinnerVerbs` | 2.1.0+ |
| Sandbox config | `sandbox` | 2.0.0+ |
| Permissions deny | `permissions.deny` | 1.0.0+ |
| `Read(...)` deny also blocks the Write tool on the same path (sensitive-file coverage since #964) | `permissions.deny` | 2.1.228+ |
| LLM hook (prompt type) | `hooks[].hooks[].type: "prompt"` | 2.0.0+ |
| Async hooks | `hooks[].hooks[].async: true` | 2.0.0+ |
| Hook handler filter | `hooks[].hooks[].if` | Tested on 2.1.316; added earlier, exact version not confirmed |
| Tool search | `env.ENABLE_TOOL_SEARCH` | 2.1.0+ |

### Component Dependencies

| Component | Depends On |
|---|---|
| `/issue-work`, `/pr-work` skills | Skills system, `gh` CLI, Bash tool |
| `/harness` skill | Skills system, Agent Teams, TeamCreate tool |
| `/release` skill | Skills system, `gh` CLI, Bash tool |
| Agent definitions (`.claude/agents/`) | Agent/subagent system |
| Auto-formatting hooks | PostToolUse hook event (`plugin/hooks/hooks.json`) |
| Memory sync scheduler | Unix scheduler only: `launchd` on macOS or `systemd` user timer on Linux/WSL |

---

## Settings Field Inventory and Stability

Every non-schema field in `global/settings.json` and `global/settings.windows.json` is
catalogued here with its status relative to the official Claude Code settings
reference: [`code.claude.com/docs/en/settings`](https://code.claude.com/docs/en/settings).
CI enforces the two global profiles as a parity contract: top-level keys,
shared `env` values, `permissions.deny`, and the Bash `permissions.allow`
surface must stay aligned. Intentional platform exceptions are explicit in
`tests/scripts/test-windows-settings-parity.sh`: POSIX-only CA-bundle
environment variables are omitted on Windows, and Windows carries a narrow
PowerShell read-only discovery allowlist.

**Status legend:**

| Status | Meaning |
|---|---|
| **Stable** | Documented on `code.claude.com/docs/en/settings`. Changes follow deprecation policy. |
| **Experimental** | Officially documented as experimental, opt-in, or subject to removal. |
| **Undocumented** | Not listed on the official settings page. May be session-only, internal, or pending documentation. |
| **POSIX-only** | Intentional macOS/Linux/WSL setting that is omitted from native Windows. |
| **Misplaced** | Documented but belongs in a different file (e.g., `~/.claude.json`). May trigger a schema warning. |

### settings.json top-level fields

| Field | Status | Min CC Version | Notes |
|---|---|---:|---|
| `$schema` | Stable | 2.0.0+ | Points to JSON Schema Store; enables editor validation. |
| `description` | Undocumented | — | Self-descriptor string; not read by Claude Code. Advisory only. |
| `version` | Undocumented | — | common_harness's own version string; not a Claude Code field. |
| `respectGitignore` | Stable | 2.0.0+ | Controls `@` file picker. Default `true`. |
| `cleanupPeriodDays` | Stable | 2.0.0+ | Session file retention. Minimum 1, rejected at 0. |
| `minimumVersion` | Stable | 2.1.199+ | **Deliberately not set** (#902). An *update floor*, not a startup guard: the CLI still launches, but `claude update` refuses every release below the value and stays put. Observed pinning 2.1.199 while 2.1.201 was current. Any value here must be a version that has already shipped. |
| `worktree.baseRef` | Stable | 2.1.0+ | Worktree fan-out base policy. This repo uses `head` for same-branch task work. A `WorktreeCreate` hook replaces the git logic and this key with it; none is registered since #1023. |
| `language` | Stable | 2.0.0+ | Preferred response language. |
| `outputStyle` | Stable | 2.0.0+ | Adjusts the system prompt (e.g. `"Explanatory"`). |
| `attribution.commit` | Stable | 2.0.0+ | Empty string hides commit attribution. |
| `attribution.pr` | Stable | 2.0.0+ | Empty string hides PR attribution. |
| `enableAllProjectMcpServers` | Stable | 2.0.0+ | Keeps project `.mcp.json` servers opt-in by default. |
| `enabledMcpjsonServers` | Stable | 2.0.0+ | Explicit allowlist of project `.mcp.json` servers. Empty by default. |
| `permissions.defaultMode` | Stable | 2.0.0+ | Valid: `default`, `acceptEdits`, `plan`, `auto`, `dontAsk`, `bypassPermissions`. |
| `permissions.deny` / `allow` / `ask` | Stable | 1.0.0+ | Permission rule arrays. Since #964 the `Read(...)` deny rules are the only file-channel sensitive-file control; they block the Write tool on the same path from 2.1.228. `**/` rules, and the sandbox read-deny built from them, are relative to the working directory. Home credential files either have a home-anchored `Read(~/...)` rule or stay readable on purpose (#973, #982); [ENFORCEMENT.md](ENFORCEMENT.md#secrets-outside-the-working-directory) gives the decision and the cost per file. The permissions reference states no minimum version for `~/` patterns. |
| `hooks` | Stable | 1.0.0+ | Lifecycle hook events. See [HOOKS.md](HOOKS.md). |
| `statusLine` | Stable | 2.1.0+ | Custom status line script. |
| `sandbox.enabled` / `autoAllowBashIfSandboxed` / `allowUnsandboxedCommands` / `excludedCommands` | Stable | 2.0.0+ | Bash sandboxing (macOS, Linux, WSL2). |
| `sandbox.network.allowedDomains` / `allowLocalBinding` | Stable | 2.0.0+ | Sandbox network policy. |
| `spinnerVerbs` | Stable | 2.1.0+ | Customize spinner action verbs. |
| `alwaysThinkingEnabled` | Stable | 2.0.0+ | Enable extended thinking by default. |
| `effortLevel` | Stable | 2.0.0+ | Valid: `low`, `medium`, `high`, `xhigh`. **Note:** `max` is NOT officially supported despite our local schema permitting it ([tracked](https://github.com/kcenon/common_harness/issues/336)). |
| `autoUpdatesChannel` | Stable | 2.1.0+ | `"stable"` or `"latest"`. |
| `skipDangerousModePermissionPrompt` | Stable | 2.0.0+ | Ignored in project settings (security). |
| `autoMode.classifyAllShell` / `soft_deny` | Documented | 2.1.335 (run) | Written only by the `auto` [guard ask mode](HOOKS.md#guard-ask-mode) (#1094), with `permissions.defaultMode: "auto"` and without `disableAutoMode`. Read from user, managed and `--settings` settings, not from project settings. Run on 2.1.335: with `classifyAllShell` a Bash allow rule no longer passes a command without the classifier; a hook `allow` still skips it, so the entries give no decision instead. |
| `hooks.PreToolUse` matcher `Bash`, on Monitor commands | Documented | 2.1.314 | A `Bash` matcher also runs on a shell command started with the Monitor tool; its `deny` and `ask` apply, its `allow` and `updatedInput` do not. This is how the guard entries cover a Monitor loop (#1122). Not run here. |
| `includeGitInstructions` | Stable | 2.0.0+ | Disables extra generated Git workflow guidance so repo rules remain authoritative. |
| `skillListingBudgetFraction` | Stable | 2.1.0+ | Caps skill listing token budget. |
| `disableSkillShellExecution` | Stable | 2.1.0+ | Prevents skill frontmatter shell execution. |
| `showTurnDuration` | **Misplaced** | 2.1.0+ | Officially belongs in `~/.claude.json`, not `settings.json`. May trigger schema validation warning in future CC versions. Consider moving. |
| `teammateMode` | **Misplaced** | 2.1.0+ | Same as above — belongs in `~/.claude.json`. Valid values: `auto`, `in-process`, `tmux`. |

> **Note:** The `harness_policies.p4_strict_schema` kill switch is documented in the [Skill Directory Layout (P4)](#skill-directory-layout-p4) section below. The expired P4 rollout-timeline hooks and their `policies/p4-timeline.json` window timestamps were retired once all windows elapsed; only the strict-schema kill switch remains.

### env fields in settings.json

| Field | Status | Min CC Version | Notes |
|---|---|---:|---|
| `env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` | **Experimental** | 2.1.0+ | Documented as experimental on `code.claude.com/docs/en/env-vars`. Set to `1` to enable agent teams. Subject to renaming or removal. |
| `env.ENABLE_TOOL_SEARCH` | Undocumented | 2.1.0+ | Deferred-tool schema loading. Mentioned indirectly on env-vars page but not formally documented. |
| `env.MAX_MCP_OUTPUT_TOKENS` | Undocumented | 2.0.0+ | MCP output token cap. Not on env-vars reference page. |
| `env.SSL_CERT_FILE` | POSIX-only | — | CA bundle path for POSIX HTTP/TLS tooling. Intentionally absent from the Windows profile. |
| `env.SSL_CERT_DIR` | POSIX-only | — | CA directory for POSIX HTTP/TLS tooling. Intentionally absent from the Windows profile. |
| `env.CLAUDE_GUARD_ASK_MODE` | common_harness | 2.1.335 (run) | Not a Claude Code field: read by the guard entries. `resolve` turns on the [guard ask mode](HOOKS.md#guard-ask-mode); absent by default. Relies on the `permission_mode` field of the `PreToolUse` input (run on 2.1.335). |
| `env.CLAUDE_GUARD_AUTO_PROFILE` | common_harness | 2.1.335 (run) | Not a Claude Code field: `1` marks the `auto` profile of the guard ask mode; without it the entries never leave a call to the auto mode classifier. |

### Operational guidance

1. **Before upgrading Claude Code**: Review Experimental/Undocumented rows. If a row disappears from code.claude.com docs entirely, the feature may be removed.
2. **When a flag silently stops working**: Run `/config` in an interactive session and check whether the field is rejected, then check code.claude.com for renaming.
3. **Misplaced fields**: The two Misplaced rows are accepted today but may trigger schema validation errors in future CC versions. A follow-up migration is tracked separately.

### Version check

No hook checks the Claude Code version: #964 removed the SessionStart version warning. Compare your version with "Known Problematic Versions" below and with the Experimental rows above before you upgrade.

---

## Skill Directory Layout (P4)

EPIC #454 P4 introduced a strict/lenient schema split. common_harness-owned skills are nested under `global/skills/_internal/` so `scripts/spec_lint.py` dispatches them through the strict schema; plugin-distributed skills stay at `plugin/skills/` and `plugin-lite/skills/` and validate against the lenient schema.

| Layer | Path | Schema mode |
|---|---|---|
| Internal | `global/skills/_internal/` | strict (when the kill switch is on) |
| Plugin | `plugin/skills/` | lenient |
| Plugin-lite | `plugin-lite/skills/` | lenient |

### Strict-schema kill switch

`scripts/spec_lint.py` resolves the kill switch with this precedence: `STRICT_SCHEMA` env var > `harness_policies.p4_strict_schema` in `~/.claude/settings.json` > default `false`. When off (the default), every skill — including `_internal/` — validates against the lenient schema; when on, `_internal/` paths use the strict variant. Enable strict validation with `STRICT_SCHEMA=1` (or by adding `"harness_policies": {"p4_strict_schema": true}` to `settings.json`); `STRICT_SCHEMA=0` forces lenient everywhere. External plugin/plugin-lite installs always validate lenient — their skill paths are unaffected.

> The expired P4 rollout-timeline hooks (`p4-timeline-guard`, `p4-timeline-reminder`) and the `policies/p4-timeline.json` window timestamps were retired after all rollout windows elapsed (2026-05-20); only the strict-schema kill switch above remains.

---

## Known Problematic Versions

The following Claude Code versions have confirmed bugs. No hook warns about them since #964; check this table before you upgrade.

| Versions | Issue | Impact |
|---|---|---|
| **2.1.69 -- 2.1.81** | Resume cache regression + sentinel replacement bug | Degraded cache efficiency; sessions may use significantly more tokens than expected |

**References:**
- Resume cache regression: [anthropics/claude-code#34629](https://github.com/anthropics/claude-code/issues/34629)
- Sentinel replacement: [anthropics/claude-code#40524](https://github.com/anthropics/claude-code/issues/40524)

> Add a row here when a new known-bad version is confirmed.

---

## Upgrade Guidance

### Upgrading common_harness

When upgrading common_harness to a new version:

1. **Check minimum Claude Code version** in the table above. If your Claude Code is older than the minimum, unsupported features will be silently ignored.

2. **Review the changelog** in [CHANGELOG.md](CHANGELOG.md) or the version-specific `VERSION_HISTORY.md` files for breaking changes.

3. **Run the install script** to deploy updated files:
   ```bash
   ./scripts/install.sh
   ```

4. **Verify the installation** after deploying:
   ```bash
   ./scripts/verify.sh
   ```

5. **Restart Claude Code** for changes to take effect. Settings, hooks, and skills are loaded at session start.

### Upgrading Claude Code

When upgrading Claude Code itself:

1. **Check for known problematic versions** in the table above. Skip those versions if possible.

2. **New hook events** added in newer Claude Code versions may enable previously-ignored hooks in your configuration. This is generally safe -- hooks are designed to be forward-compatible.

3. **Test hooks after upgrade** by starting a new session with `claude --debug` and looking for hook errors.

### Cross-Platform Notes

- macOS/Linux uses `.sh` hook scripts; Windows uses `.ps1` variants
- The `settings.windows.json` maps hooks to PowerShell equivalents
- Use `install.ps1` on Windows instead of `install.sh`
- PowerShell 7+ (`pwsh`) is required for Windows support
- Memory sync scheduler automation is Unix-only: macOS uses `launchd`, Linux uses a `systemd` user timer, and Windows users should run the Linux path through WSL. Native PowerShell scheduling is not supported for memory sync.

### PowerShell parity status

The README v1.7.0 changelog originally claimed "All 42 bash scripts now have PowerShell counterparts". That wording was inaccurate and has been retracted. The current authoritative coverage for the Claude Code hook entries in `adapters/claude/hooks/` (the core guards they call, in `core/guards/`, ship as the same pairs):

| Surface | Bash count | PowerShell count | Coverage |
|---|---:|---:|---:|
| `adapters/claude/hooks/*.sh` | 6 | 6 | 6/6 (100%) |

The counts cover paired guards only: `bash-sensitive-read-guard.ps1` and `shell-env-secret-guard.ps1` are Windows-only (#964), because macOS and Linux cover secret reads through the shell with the Bash sandbox read-deny (for files under the working directory, plus the home-anchored rules; see [ENFORCEMENT.md](ENFORCEMENT.md#secrets-outside-the-working-directory) for the list and the files left readable on purpose) while Windows has no OS sandbox, so both are excluded from the counts and from the parity audit.

The `*.sh` ↔ `*.ps1` mapping is 1:1 for guards; the parity audit job in `.github/workflows/validate-hooks-doc.yml` fails the PR if the counts diverge. The same job also compares this hardcoded table against the live hook count so the documented coverage cannot drift silently.

Dispatchers (`adapters/claude/hooks/*-dispatcher.*`) are excluded from both counts. A dispatcher is a per-platform execution strategy rather than a policy guard: the Windows Bash dispatcher exists because one `pwsh` cold start per guard on every Bash tool call dominated hook latency (15 guards before #964, 4 since), whereas POSIX spawns a cheap `bash` per guard and has nothing to consolidate. Its two files are two stages, not a pair: `bash-guard-dispatcher.sh` runs in the hook's own bash process and starts `bash-guard-dispatcher.ps1` only for a call a guard rule could match (#1041). Windows guard coverage is enforced separately by `tests/scripts/test-windows-hooks-parity.sh`, which diffs the dispatcher's routing table against the POSIX registrations.

Behavioral PowerShell hook coverage runs twice: the Linux/macOS hook workflow
executes `tests/hooks/test-runner.ps1` under `pwsh`, and the native Windows job
executes the same runner on `windows-latest` to catch Windows console encoding,
path, and shell behavior differences.

The script that produces the live count: `bash -c 'b=$(find adapters/claude/hooks -maxdepth 1 -type f -name "*.sh" ! -name "*-dispatcher.sh" | wc -l); p=$(find adapters/claude/hooks -maxdepth 1 -type f -name "*.ps1" ! -name "*-dispatcher.ps1" | wc -l); echo "$p/$b"'`.

#### Cross-platform `timeout` fallback (`core/guards/lib/timeout-wrapper.sh`)

`merge-gate-guard.sh` bounds its `gh pr checks` call via `_run_with_timeout`. The
wrapper resolves to the first available implementation, in this order:

1. **GNU `timeout`** — present on Linux (coreutils) and BSD distros that ship coreutils.
2. **`gtimeout`** — installed by `brew install coreutils` on macOS.
3. **`perl alarm`** — universal fallback. macOS ships `/usr/bin/perl` by default, so vanilla machines without Homebrew coreutils still get a bounded call.
4. **Pure-bash `wait`/`kill`** — last-resort fallback for minimal images (e.g. busybox) that lack perl.

All branches normalize to GNU-timeout exit semantics (exit 124 on budget exceeded). The PowerShell guard uses `Start-Job` + `Wait-Job -Timeout` for the same contract. Override the budget with `GH_CHECKS_TIMEOUT_SEC` (default `10`).

---

## Codex CLI

The Codex target of the installers (`--tools codex`, `INSTALL_TOOLS`, or Codex CLI found on the machine; the older `--codex`, `--codex-only` and `INSTALL_CODEX` still work; see [docs/guides/CODEX.md](docs/guides/CODEX.md)) was run against **`codex-cli 0.172.0`** on macOS on 2026-12-02: the POSIX entry registered as a session-flag `PreToolUse` hook allowed, blocked and turned an ask into a block as designed. The installed `hooks.json`, the `/hooks` trust step and the Windows entry were not run against Codex.

What the target relies on, read in the `rust-v0.172.0` source:

- Hooks are a stable feature, on by default (`codex features list`).
- A user `hooks.json` accepts only the top-level keys `description` and `hooks`; a `command` handler takes `command`, `commandWindows`, `timeout`, `async` and `statusMessage`.
- Codex starts a hook command with the user's shell (`$SHELL -lc`) on POSIX and with `cmd.exe /C` on Windows, and sends `tool_name` `Bash` for every shell tool.
- Trust is stored as `trusted_hash` under `[hooks.state."<hooks.json path>:pre_tool_use:<group>:<handler>"]` in the user's `config.toml`, and the hash covers the hook definition, not the script it runs.

The `config.toml` templates and `rules/default.rules` of the target were checked against **`codex-cli 0.172.0`** on macOS on 2026-12-04, in a temporary `CODEX_HOME`: each template loads under `codex --strict-config doctor --json` with no startup warning, and `codex execpolicy check` loads the rules and gives each of their examples the declared decision. `tests/scripts/test-codex-rules.{sh,ps1}` repeat the rules check wherever `codex` is installed. Neither file was used in a Codex session, and nothing was run on Windows.

Codex `0.173.0` changed how a failing hook is handled (`onFailure`); it was not run. A Codex upgrade repeats `tests/cross-tool/run-codex.sh` and the three checks of the guide.

---

*Last updated: 2026-12-05 | common_harness v1.17.0*
