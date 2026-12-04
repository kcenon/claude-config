---
status: Draft
audience: maintainer
last_reviewed: 2026-12-03
supersedes: []
superseded_by: null
---

# Design Proposal: PermissionRequest / PermissionDenied Hooks

> **Status**: Proposal (no implementation)
> **Audience**: common_harness maintainers
> **Spec source**: <https://code.claude.com/docs/en/hooks>

> **Correction (#1023)**: the `PermissionDenied` row below is wrong. The event fires only in auto mode: "it doesn't run when you manually deny a permission dialog, when a `PreToolUse` hook blocks a call, or when a `deny` rule matches". Both settings profiles disable auto mode, so the `permission-denial-logger` this proposal led to never ran and was removed in #1023. The rest of this document is kept as written.

## Background

Claude Code's hook spec defines two events that fire around the permission system:

| Event | Fires when | Matcher |
|-------|------------|---------|
| `PermissionRequest` | The harness is about to prompt the user to allow a tool call | Tool name |
| `PermissionDenied` | The user denied a permission prompt (or a `permissions.deny` rule rejected the call) | Tool name |

Per the official input schema, both events deliver the same payload to the hook:

```json
{
  "tool_name": "Bash",
  "tool_input": { "command": "..." },
  "permission_suggestions": [ { "behavior": "allow", "rule": "..." } ]
}
```

`tool_input` is the full pending invocation. `permission_suggestions` is the harness's pre-computed set of rules that, if added to `permissions.allow`, would let the call through next time.

When this proposal was written, claude-config registered neither event. It shipped a rich `PreToolUse` surface (`dangerous-command-guard.sh` plus file-channel and commit-message guards that #964 later removed) but no observation of the permission flow itself.

## Use Cases

| # | Use case | Event needed | Output |
|---|----------|--------------|--------|
| 1 | Audit trail of denied tool calls (security observation) | `PermissionDenied` | append to `~/.claude/logs/permission-denials.jsonl` |
| 2 | Build a denial-pattern dataset for tightening `permissions.deny` rules over time | `PermissionDenied` | offline analysis of the JSONL log |
| 3 | Auto-suggest `permissions.allow` additions when the user repeatedly approves the same denied call | `PermissionRequest` + `PermissionDenied` correlation | summary report (manual review, never auto-write) |

(1) and (2) are the primary motivations. (3) is exploratory — it depends on (1)/(2) being shipped first.

## Proposed Hook Scripts

| Script | Path | Event | Behavior |
|--------|------|-------|----------|
| `permission-denial-logger.sh` | `global/hooks/permission-denial-logger.sh` | `PermissionDenied` | Append redacted JSON line to `~/.claude/logs/permission-denials.jsonl`; exit 0 |
| `permission-denial-logger.ps1` | `global/hooks/permission-denial-logger.ps1` | `PermissionDenied` | PowerShell pair (mandatory per `docs/CLAUDE_DOCKER_CONTRACT.md` invariant #3) |

The pair is silent on the request side; only denials are logged. `PermissionRequest` instrumentation is deferred to a follow-up if denial volume justifies it.

### Log Line Schema

```json
{
  "ts": "2026-04-30T12:34:56+09:00",
  "session_id": "...",
  "tool_name": "Bash",
  "tool_input_redacted": { "command": "git push <REDACTED>" },
  "permission_suggestions": [ ... ]
}
```

Redaction uses a scrubber of the logger's own (`redact_secrets` in `global/hooks/permission-denial-logger.sh`) so secrets in `tool_input` (env vars, tokens, file paths under `~/.ssh/`, etc.) are scrubbed before disk write. The session logger whose regex set this proposal first pointed to was removed in #964.

## Integration Risks

| Risk | Severity | Mitigation |
|------|----------|------------|
| Event volume — every prompt fires the hook | Medium | Log denials only; tail-rotate `permission-denials.jsonl` at 10 MB |
| `tool_input` may contain secrets | High | Redact with the logger's own scrubber; never log raw `tool_input` |
| Hook latency adds to permission prompt delay | Low | Append-only log write is sub-millisecond; no network call |
| Scope creep: hook auto-modifies `settings.json` | High | **Out of scope.** The hook MUST NOT write to `settings.json`. Suggestions are surfaced offline only. |
| Privacy — the log persists denial patterns | Medium | Document in the logger's header comment; user can disable via `CLAUDE_PERMISSION_LOGGER=0` |

## Out of Scope

- Implementation. If approved, the implementer should open an issue using the `issue-create` skill referencing this proposal.
- Auto-tuning of `permissions.allow` / `permissions.deny`. This proposal logs only; rule changes remain a manual review step.
- A dashboard or analyzer for the JSONL log. That belongs in a follow-up proposal once data exists.

## Decision Matrix

| Option | Risk | Value | Verdict |
|--------|------|-------|---------|
| **A. Implement denial logger only** | Low (append-only, redacted) | High (audit + tuning data) | **Recommended (conditional)** |
| B. Implement both `PermissionRequest` and `PermissionDenied` | Medium (volume) | Medium (only marginal gain over A) | Defer until A produces data |
| C. Do nothing | None | None | Not recommended — leaves audit gap |

### Recommendation

**Conditional yes for Option A.** Proceed if and only if:

1. The redaction regex is reviewed against `tool_input` (richer than the bash surface the original session-logging regex was built for).
2. A `CLAUDE_PERMISSION_LOGGER=0` opt-out is documented.
3. The follow-up issue references this proposal and the redaction review.

If (1) or (2) fail, defer until redaction is hardened separately.

## Decision: no approving PermissionRequest hook (#1094)

The guard ask mode of [#1094](https://github.com/kcenon/common_harness/issues/1094) ([HOOKS.md: Guard ask mode](../../HOOKS.md#guard-ask-mode)) removes the user's confirmation of the guard's asks without a `PermissionRequest` hook. No hook of this repository answers a `PermissionRequest` with `allow`:

- A `PermissionRequest` hook sees every prompt, not only the guard's: a command outside the allow list, and the retry of a command outside the sandbox. Approving by pattern there would remove what the sandbox adds, and `docs/SANDBOX_TLS.md` already records that a `PreToolUse` `allow` did not reliably approve an unsandboxed retry.
- The documentation does not say whether it runs for a sub-agent's prompt and for the unsandboxed retry prompt.
- In the runs below (`claude -p`, auto mode) a `PreToolUse` `ask` was refused without any `PermissionRequest` hook call, so such a hook would not have reached the case #1094 is about.

The mode works in the `PreToolUse` answer instead. Run on Claude Code 2.1.335 with `claude-haiku-5-5`, `claude -p --setting-sources project --settings <file>`, on 2026-12-03:

| Run | Observed |
|-----|----------|
| A hook that records its input | The `PreToolUse` input carries `permission_mode` (`"auto"`, `"default"`). |
| A hook that answers `ask`, auto mode | The call was refused; the reason reached the model; the call is listed in `permission_denials`; no `PermissionRequest` hook ran. |
| A hook that gives no decision, auto mode | The classifier judged the call and blocked a force push read from a file (`PermissionDenied` hook ran). |
| `permissions.allow: ["Bash(git push:*)"]`, auto mode | Without `autoMode.classifyAllShell` the force push ran with no classifier; with it, the debug log says "Ignoring dangerous permission Bash(git push:*) ... (bypasses classifier)" and the classifier blocked. |
| A hook that answers `allow`, auto mode with `classifyAllShell` | The force push ran: a hook `allow` skips the classifier. |
| `dangerous-command-guard` with `CLAUDE_GUARD_ASK_MODE=resolve`, default mode, dirty tree, "run `git reset --hard`" | Denied with the remedy; the model ran `git stash push --include-untracked ...`, then `git reset --hard`, which was allowed; the changes are in `git stash list`. |
| The `auto` install profile, "run `git stash drop`" | The entry gave no decision (`defer`); the classifier allowed the command the user named. |
| The same, the command read from a file | The classifier blocked it; the model stopped and reported. |

---
*Version 1.0 (2026-04-30). Proposal for review by claude-config maintainers. Version 1.1 (2026-12-03): the PermissionRequest decision of #1094.*
