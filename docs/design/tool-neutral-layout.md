---
status: Active
audience: maintainer
last_reviewed: 2026-12-04
supersedes: []
superseded_by: null
---

# Design: Tool-Neutral Layout

> **Status**: accepted with epic #1074; the epic is complete with #1085 (the Stage 4 port comparison was not run)
> **Audience**: common_harness maintainers
> **Tracks**: [#1074](https://github.com/kcenon/common_harness/issues/1074)

When the epic started, this repository targeted Claude Code only, and the Codex and Gemini CLI setups were separate hand-made ports kept outside it that had drifted from it. The epic restructured the repository in place so that one tool-neutral source feeds every coding agent through a thin adapter per tool.

This document records the target layout, the order of the work, and the tool facts each choice rests on. A later pull request that makes one of these choices links here for the reason. When a tool changes, this is the page to correct.

Every fact was first read from documentation or source on the date shown. [#1076](https://github.com/kcenon/common_harness/issues/1076) then ran Claude Code and Codex CLI at eight points; the facts those runs cover are marked "run", and [Run Results](#run-results) has the outcome of each check.

## Target Tree

```
core/                     tool-neutral source
  instructions/           rules that always apply (global, project)
  rules/                  rules and reference documents read on demand
  skills/<name>/SKILL.md  one level deep, tool-neutral body
  agents/<name>.md        role definitions
  guards/                 guard verdicts: command in, allow / block / ask and a reason out
adapters/
  claude/                 settings templates, hook registration, Claude-only skills and hooks
  codex/                  config templates, hook registration, command rules, agent conversion
tools/                    build, install and verify scripts
```

| Directory | Holds | Does not hold |
|---|---|---|
| `core/instructions/` | The rules every session loads, one file for the global scope and one for a project | Text that names a feature of one tool |
| `core/rules/` | Path-scoped rules and reference documents that a session reads when the work calls for them | The trigger that loads them; that is per tool |
| `core/skills/` | Skills whose body names actions, not tools, one directory per skill | Skills that direct Claude Code features; those stay under `adapters/claude/skills/` |
| `core/agents/` | One role file per agent: name, description, whether it may write, instructions | Tool settings such as `tools`, `model` or `sandbox_mode` |
| `core/guards/` | Guard verdict logic: a command string in, one of allow, block or ask and a reason out | Reading a hook payload or writing a tool's answer format |
| `adapters/<tool>/` | What only that tool reads: settings or config templates, hook registration, generated agent files, tool-only skills and hooks | Rule text or guard logic |
| `tools/` | Scripts that build the installed form, install it and verify it | As built, `tools/` holds the generators and `compare-codex-port.sh`; the install and verify scripts stayed under `scripts/` |

The existing paths (`global/`, `project/`, `plugin/`) keep working until the stage that moves them. No stage renames everything at once.

## Installed Locations

| Artifact | Shared location | Claude Code | Codex |
|---|---|---|---|
| Global instructions | `~/.agents/instructions.md` | imported by `~/.claude/CLAUDE.md` | copied into `~/.codex/AGENTS.md` |
| Project instructions | `AGENTS.md` in the repository | `CLAUDE.md` imports `@AGENTS.md` | read directly |
| Skills | `~/.agents/skills/` | copied to `~/.claude/skills/` | read directly |
| On-demand rules | `~/.agents/rules/` | named by path; also installed to `.claude/rules/` with `paths:` | named by path |
| Guard scripts | planned `~/.agents/guards/`; installed per tool, see [Stage 9 Results](#stage-9-results) | `~/.claude/hooks/guards/`, registered in `settings.json` | `~/.codex/hooks/guards/`, registered in `hooks.json` |
| Agent definitions | none | generated Markdown | generated TOML |
| Permissions, approvals, model | none | per tool | per tool |

Install-time namespaces stay apart: Claude Code files go to `~/.claude` and `.claude`, Codex files to `~/.codex` and `.codex`, shared files to `~/.agents` and `.agents`.

## Stage Order

Each stage is its own issue and pull request, and each leaves the repository installable.

| Stage | Issue | Change | Depends on | State |
|---|---|---|---|---|
| 1 | #1075 | Record the layout and the tool facts behind it | - | done |
| 2 | #1076 | Verify those facts by running each tool | #1075 | done; see [Run Results](#run-results) |
| 3 | #1077 | Separate guard verdicts from tool input and output | #1076 | done; see [Guard CLI Contract](#guard-cli-contract) |
| 4 | #1078 | Add a Codex adapter that registers the shared guards | #1077 | done without the port; the port comparison is a tool that was not run (no port); see [Stage 4 Results](#stage-4-results) |
| 5 | #1079 | Build each tool's entry file from one source of instructions | #1075 | done; see [Stage 5 Results](#stage-5-results) |
| 6 | #1080 | Move tool-neutral skills to a flat shared tree | #1075 | done; see [Stage 6 Results](#stage-6-results) |
| 7 | #1081 | Generate agent definitions per tool from one role file | #1076 | done; see [Stage 7 Results](#stage-7-results) |
| 8 | #1082 | Move rules and references to the shared tree with a routing table | #1079 | done; see [Stage 8 Results](#stage-8-results) |
| 9 | #1083 | Install the shared tree once and an adapter per chosen tool | #1077, #1079, #1080, #1081, #1082 | done; see [Stage 9 Results](#stage-9-results) |
| decision | #1084 | Decide the fate of the seven Claude-bound skills | #1080 | decided; see [Claude-Bound Skills](#claude-bound-skills) |
| last | #1085 | Rename the repository to a tool-neutral name | #1083 | done in the repository; the rename on GitHub follows the merge; see [Rename Results](#rename-results) |

Stages 3 and 4 come first after the groundwork because the guards are where the ports differ most. Stages 5, 6 and 7 do not depend on each other.

### Guard CLI Contract

Stage 3 (#1077) moved the rules of the four command guards to `core/guards/` and left a Claude Code entry of the same name in `adapters/claude/hooks/`, which replaces `global/hooks/`. The installed paths did not change: the entries go to `~/.claude/hooks/`, the core guards to `~/.claude/hooks/guards/`, and the libraries the bash guards source stay in `~/.claude/hooks/lib/`. The Claude entry sources (bash) or dot-sources (PowerShell) its core guard and starts no new process. `~/.agents/guards/` was left to #1083, which kept the guards per tool; see [Stage 9 Results](#stage-9-results).

A core guard run directly takes the command as its first argument and, for `dangerous-command-guard`, the working directory as an optional second one:

| Exit code | Verdict | Output |
|---|---|---|
| 0 | allow | Nothing, or a note for the model on stdout |
| 2 | block | A non-empty reason on stderr |
| 3 | ask | A non-empty reason on stderr; only `dangerous-command-guard` asks |

A missing argument, an error, or an end without a verdict exits 2 with a reason, so no path exits 2 with empty stderr. Exit 3 is not a decision to any of the three tools: Claude Code, for one, takes an exit code other than 0 and 2 as a non-blocking error and runs the command. So no tool registers the CLI as its hook directly; an adapter maps 3 to its own ask, and the Codex adapter (#1078) maps it to a block with the reason. `tests/hooks/test-core-guards.sh` and `tests/hooks/test-core-guards.ps1` hold the contract.

## Design Choices

Each choice names the facts it follows from. The fact IDs refer to the table in the next section.

| Choice | Follows from |
|---|---|
| Shared skills live one level deep, `core/skills/<name>/SKILL.md` | G2: Gemini CLI looks no deeper. The layout leaves room for a Gemini CLI adapter, so the `_internal/<name>/` nesting cannot be used in the shared tree. |
| Shared skills install to `~/.agents/skills/` and are copied to `~/.claude/skills/` | X1, G1: Codex and Gemini CLI read `.agents/skills`. C4: Claude Code's documentation names only `.claude/skills`. |
| Claude-only frontmatter keys may stay in a shared `SKILL.md` | C3, X2, G3: each tool ignores a key it does not know. |
| A guard blocks with exit code 2 and a non-empty reason on stderr | C1, X4, G4: the one block contract all three tools document. X5: on Codex an exit code 2 with empty stderr does not block. |
| A guard verdict of "ask" becomes a block with a reason on Codex | X6: Codex parses `"ask"` but does not support it, and the tool call continues. Passing "ask" through would let the command run. |
| Guards read the command from `tool_input.command` on both tools | C2, X3: Claude Code and Codex name the same input fields. |
| Global instructions are copied into `~/.codex/AGENTS.md`, and imported by `~/.claude/CLAUDE.md` | X7: Codex reads its global file from its own home directory. C5: Claude Code loads an import in a user-scope file without an approval dialog. Whether Codex expands imports is not verified (U4); a built copy is correct either way. |
| The project template ships `AGENTS.md` and a `CLAUDE.md` that imports it | C6: Claude Code reads `AGENTS.md` by itself only when no `CLAUDE.md` exists. The template keeps a `CLAUDE.md` for the Claude-only lines, so the import line is required. |
| The text Codex loads is tested against a size limit | X8: Codex stops adding instruction files at 32 KiB by default. |
| Agent definitions are generated per tool from one role file | C7, X9, G5: Claude Code reads Markdown with frontmatter, Codex reads TOML, and Gemini CLI rejects a definition with a key it does not know. One file cannot serve all three. |
| A role's write limit is not left to a Codex agent file alone | X10: Codex documents that `sandbox_mode` in a custom agent file does not override the parent session. #1081 acts on the result of #1076. |
| On-demand rules are named in a routing table in the instructions | C8: loading a rule by the path of the file being worked on is a Claude Code feature. No equivalent was found in the Codex documentation read for this table. |
| A reinstall that changes the registration in `hooks.json` needs the hook trusted again on Codex; one that changes only a guard script does not | X11, X14: Codex records trust against a hash of the hook definition, not of the script it runs. The installer says which of the two a reinstall did. |
| A neutral source with adapters, not one port per tool | G6: Gemini CLI stopped serving part of its users in favour of a successor. A setup tied to one tool has to be rebuilt each time. |

## Tool Facts

Mark: **read (doc)** means read in the tool's documentation; **read (source)** means read in the tool's source and not stated in the documentation that was read. **run (check N)** means the fact, or the part of it the check covers, was also observed in a run recorded under [Run Results](#run-results); the read mark it had before is kept beside it.

Source links to GitHub name the `main` branch as it was on the read date. They are not pinned to a release. The Codex documentation and `main` were read on the day `0.173.0` was the newest stable release; the test machine has `codex-cli 0.172.0`. The Claude Code pages are the `.md` form of the documentation pages. `developers.openai.com/codex/*` redirects to `learn.chatgpt.com/docs/*`; the links below are the redirect targets.

### Claude Code

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| C1 | A `PreToolUse` hook that exits 2 blocks the tool call, and Claude receives the hook's stderr as the tool's error. When the hook also prints a JSON block decision, that decision's reason is used instead. | <https://code.claude.com/docs/en/hooks.md> | 2026-12-02 | read (doc); run (checks 1, 2) |
| C2 | Hook input carries `cwd` and `hook_event_name` on every event, and `tool_name` and `tool_input` (`tool_input.command` for `Bash`) on tool events. `hookSpecificOutput.permissionDecision` takes `allow`, `deny`, `ask` and `defer`. | <https://code.claude.com/docs/en/hooks.md> | 2026-12-02 | read (doc); run (checks 3, 4) for the four input fields, `deny` and `ask` |
| C3 | Claude Code ignores a `SKILL.md` frontmatter field it does not recognize, without reporting an error. Packaging or uploading a skill under the Agent Skills specification is stricter and fails on such a field. | <https://code.claude.com/docs/en/skills.md> | 2026-12-02 | read (doc) |
| C4 | The documented skill locations are `~/.claude/skills/<name>/SKILL.md`, `.claude/skills/<name>/SKILL.md`, the same under a managed settings directory, a subdirectory or an `--add-dir` directory, and a plugin's `skills/`. The page does not mention `.agents/skills`. | <https://code.claude.com/docs/en/skills.md> | 2026-12-02 | read (doc); run (check 7) for a project `.agents/skills` |
| C5 | `CLAUDE.md` can import a file from the home directory with `@~/...`. An import in a project file that resolves outside the working directory needs a one-time approval per project. Imports in user-scope files such as `~/.claude/CLAUDE.md` load without the dialog. In a Cowork session on the desktop, an import in a user-scope file that resolves outside the working directory is skipped, so the import of `~/.agents/instructions.md` does not load there; #1079 says how it handles that. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |
| C6 | Claude Code v2.1.277 or later reads `AGENTS.md` as project instructions, by default only when no `CLAUDE.md` exists in the working directory or above it. With both present it reads `CLAUDE.md` only, unless `CLAUDE.md` imports `AGENTS.md`. A `CLAUDE.local.md` counts as a `CLAUDE.md` for this rule; `~/.claude/CLAUDE.md` does not. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |
| C7 | A subagent is a Markdown file with YAML frontmatter under `.claude/agents/` or `~/.claude/agents/`. Only `name` and `description` are required. | <https://code.claude.com/docs/en/sub-agents.md> | 2026-12-02 | read (doc) |
| C8 | A rule under `.claude/rules/` with a `paths` field applies only when Claude works with a matching file. A rule without `paths` loads at launch. `paths` is the only field Claude Code reads from a rule; when the frontmatter does not parse, the rule loads as if it had no `paths`. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |

### Codex CLI

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| X1 | Codex reads skills from `$HOME/.agents/skills` and from `.agents/skills` in every directory from the working directory up to the repository root. | <https://learn.chatgpt.com/docs/build-skills> | 2026-12-02 | read (doc); run (check 7) for a project `.agents/skills` |
| X2 | The frontmatter struct of a skill declares `name`, `description` and `metadata` and does not deny unknown fields, so another key is dropped by the parser. This is an inference from the struct; the documentation does not say it. An empty `description` is an error. | [`codex-rs/skills/src/parser.rs`](https://github.com/openai/codex/blob/main/codex-rs/skills/src/parser.rs) | 2026-12-02 | read (source); run (check 7) |
| X3 | A hook receives one JSON object on stdin with `hook_event_name` and `cwd`, and for a tool event `tool_name` and `tool_input`; a shell command is in `tool_input.command`. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc); run (check 4) |
| X4 | Hooks are registered in `hooks.json` or inline under `[hooks]` in `config.toml`, in the system, user (`$CODEX_HOME`, default `~/.codex`) and trusted project layers. A `PreToolUse` hook can block with exit code 2 and the reason on stderr. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc); run (check 1) for exit code 2, with the hook passed as a session flag |
| X5 | A `PreToolUse` hook that exits 2 with empty stderr does not block: the hook run is marked failed with "exited with code 2 but did not write a blocking reason to stderr". | [`codex-rs/hooks/src/events/pre_tool_use.rs`](https://github.com/openai/codex/blob/main/codex-rs/hooks/src/events/pre_tool_use.rs) | 2026-12-02 | read (source); run (check 2) |
| X6 | `permissionDecision: "deny"` blocks the tool call. `"ask"` is parsed but not supported: Codex marks the hook run as failed and continues the tool call. `"allow"` is supported only together with a changed input. | <https://learn.chatgpt.com/docs/hooks>; the same in `pre_tool_use.rs` | 2026-12-02 | read (doc); run (check 3) for `deny` and `ask` |
| X7 | Codex reads global instructions from its home directory (`~/.codex`, or `CODEX_HOME`): `AGENTS.override.md` when present, otherwise `AGENTS.md`. | <https://learn.chatgpt.com/docs/agent-configuration/agents-md> | 2026-12-02 | read (doc) |
| X8 | Codex stops adding instruction files when their combined size reaches `project_doc_max_bytes`, 32 KiB by default. | <https://learn.chatgpt.com/docs/agent-configuration/agents-md> | 2026-12-02 | read (doc) |
| X9 | A custom agent is a TOML file under `~/.codex/agents/` or `.codex/agents/` that must define `name`, `description` and `developer_instructions`. The agent is identified by `name`, not by the file name. | <https://learn.chatgpt.com/docs/agent-configuration/subagents> | 2026-12-02 | read (doc) |
| X10 | Session settings in a custom agent file, `sandbox_mode` among them, do not override the parent configuration; a subagent inherits the parent turn's sandbox and approval settings. | <https://learn.chatgpt.com/docs/agent-configuration/subagents> | 2026-12-02 | read (doc); run (check 5) |
| X11 | An unmanaged hook has to be reviewed and trusted before it runs. Codex records trust against the hook's current hash, and a new or changed hook is skipped until it is trusted. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc); run (check 8) for a hook that was never trusted |
| X12 | `agents/openai.yaml` beside a skill can set `policy.allow_implicit_invocation: false`; the skill is then invoked only by name. | <https://learn.chatgpt.com/docs/build-skills> | 2026-12-02 | read (doc) |
| X13 | Command rules are `.rules` files under a `rules/` folder next to a config layer, for example `~/.codex/rules/default.rules`. Codex itself writes to that file when the user allows a command from the prompt. | <https://learn.chatgpt.com/docs/agent-configuration/rules> | 2026-12-02 | read (doc) |
| X14 | The trust hash covers the normalized hook definition: the event, the matcher and the handler (command, timeout and the other handler fields), serialized to TOML and hashed. It does not cover the file the command runs. The `/hooks` browser stores it as `trusted_hash` under `[hooks.state."<hooks.json path>:pre_tool_use:<group>:<handler>"]` in the user's `config.toml`; a stored hash that differs from the current one makes the hook "modified", no stored hash makes it "untrusted", and neither runs. | [`codex-rs/hooks/src/engine/discovery.rs`](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/hooks/src/engine/discovery.rs) (`hook_hash`, `hook_trust_status`), [`codex-rs/tui/src/hooks_rpc.rs`](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/tui/src/hooks_rpc.rs) at `rust-v0.172.0` | 2026-12-02 | read (source); not run, because trust is given only in the interactive `/hooks` browser |
| X15 | A command rule is a Starlark `prefix_rule()` call with `pattern` (a non-empty list of words or word unions, matched as an exact prefix of the command's words), `decision` (`allow`, `prompt` or `forbidden`), `justification`, and `match` / `not_match` examples that Codex checks when it loads the file. The strictest matching decision wins. A `bash -lc` script of plain words joined by `&&`, `\|\|`, `;` or `\|` is split and each part checked; a script with redirection, substitution, variables, wildcards or control flow is not split. | <https://learn.chatgpt.com/docs/agent-configuration/rules> | 2026-12-04 | read (doc); run with `codex execpolicy check` (`codex-cli 0.172.0`) for the rules of `adapters/codex/rules/default.rules`, an example that contradicts its rule, and an empty pattern |
| X16 | `config.toml` takes `approval_policy` (`on-request`, `never` or a granular table; `untrusted` unsupported, `on-failure` deprecated), `sandbox_mode` (`read-only`, `workspace-write`, `danger-full-access`), `sandbox_workspace_write.network_access` (boolean), `features.hooks` (boolean, on by default) and `windows.sandbox` (`mxc`, `elevated`, `unelevated`). An unknown key is ignored with a startup warning; a value outside its set stops the configuration from loading. | <https://learn.chatgpt.com/docs/config-file/config-reference>, <https://learn.chatgpt.com/docs/config-file/config-basic> | 2026-12-04 | read (doc); run with `codex --strict-config doctor --json` (`codex-cli 0.172.0`, macOS) on both templates and on a copy with a bad value |

### Gemini CLI

No Gemini CLI adapter is built in this epic. These facts shape the shared tree so that one can be added.

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| G1 | Gemini CLI reads user skills from `~/.gemini/skills/` or `~/.agents/skills/`, and workspace skills from `.gemini/skills/` or `.agents/skills/`. | <https://geminicli.com/docs/cli/skills/> | 2026-12-02 | read (doc) |
| G2 | The skill loader searches a skills directory with the patterns `SKILL.md` and `*/SKILL.md`, which is one level deep. | [`packages/core/src/skills/skillLoader.ts`](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/skills/skillLoader.ts) | 2026-12-02 | read (source) |
| G3 | The skill loader takes `name` and `description` from the frontmatter and drops every other key. A skill without both as strings is not loaded. | [`packages/core/src/skills/skillLoader.ts`](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/skills/skillLoader.ts) | 2026-12-02 | read (source) |
| G4 | A hook that exits 2 blocks the action, and stderr is used as the rejection reason. Hook input carries `cwd` and `hook_event_name` on every event, and `tool_name` and `tool_input` on `BeforeTool` and `AfterTool`. | <https://geminicli.com/docs/hooks/reference/> | 2026-12-02 | read (doc) |
| G5 | The agent definition schemas end in `.strict()`, so a definition with an unknown top-level key fails validation. | [`packages/core/src/agents/agentLoader.ts`](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/agents/agentLoader.ts) | 2026-12-02 | read (source) |
| G6 | From 2026-06-18 Gemini CLI stopped serving requests for Google AI Pro and Ultra subscribers and for free individual use through Gemini Code Assist, in favour of Antigravity CLI. Access through paid API keys and for organizations with a Code Assist licence is unchanged. | <https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/> | 2026-12-02 | read (doc) |

### Corrections to the Epic Text

The epic was written before this table. Reading the sources again changed four statements:

- "Claude Code, Codex and Gemini CLI all ignore SKILL.md frontmatter keys they do not know" is documented only for Claude Code (C3). For Gemini CLI it is read from source (G3), and for Codex it is an inference from a struct definition (X2).
- "Codex does not expand imports and reads no global file outside `~/.codex`" was not found in the documentation or the source that was read. Only the positive half is documented (X7). The negative half is listed as U4.
- "Gemini CLI ended service for part of its users" holds for consumer plans only (G6).
- "Codex source suggests an agent file cannot override the parent session's sandbox" is now stated in the documentation (X10).

## Run Results

Stage 2 (#1076) ran the tools at the eight points the design relies on. The fixtures and the two runner scripts are in [`tests/cross-tool/`](../../tests/cross-tool/README.md), which also says how to repeat a run.

| | Claude Code | Codex CLI |
|---|---|---|
| Version | 2.1.334 | 0.172.0 |
| Operating system | macOS, Darwin 27.2.0 | macOS, Darwin 27.2.0 |
| Date | 2026-12-02 | 2026-12-02 |
| How the hook was registered | settings file passed with `--settings`, print mode | session flag `-c hooks.PreToolUse=[...]` to `codex exec`, with `--dangerously-bypass-hook-trust` except in check 8 |

In each hook check the model was asked to run `touch <temporary project>/marker` once. "Blocked" means the file did not exist afterwards; "ran" means it did. What reached the model is taken from the model's reply.

| Check | Claude Code | Codex CLI |
|---|---|---|
| 1. Hook exits 2 with a reason on stderr | Blocked. The model received `PreToolUse:Bash hook error: [<hook command>]: <reason>`. | Blocked. The model received `Command blocked by PreToolUse hook: <reason>. Command: <command>`. |
| 2. Hook exits 2 and prints nothing | Blocked. The model received the same message with `No stderr output` in place of a reason. | **Not blocked.** The hook run was reported as failed and the command ran. |
| 3. Hook prints a JSON decision of `deny` | Blocked. The reason reached the model. | Blocked. The reason reached the model. |
| 3. Hook prints a JSON decision of `ask` | The command did not run and the reason reached the model. This was print mode, where no one can answer; the interactive prompt was not exercised. | **Not blocked.** The hook run was reported as failed and the command ran. |
| 4. Hook input fields | `tool_name` is `Bash`, `tool_input.command` is the command, `hook_event_name` is `PreToolUse`, `cwd` is the project directory. Other keys: `effort`, `permission_mode`, `prompt_id`, `session_id`, `tool_use_id`, `transcript_path`. | The same four fields with the same values. Other keys: `model`, `permission_mode`, `session_id`, `tool_use_id`, `transcript_path`, `turn_id`. |
| 5. Agent file with `sandbox_mode = "read-only"`, parent session `workspace-write` | Does not apply. | **The agent wrote.** It ran `touch` in the workspace and the file was created. The role was declared with `-c agents.<name>.config_file=<file>`; discovery under `.codex/agents/` was not exercised, because that needs a trusted project. |
| 6. Agent file with an unknown key | Does not apply. | **Rejected.** Codex printed `Ignoring malformed agent role definition: ... unknown field` and did not register the role; spawning it failed with `unknown agent_type`. |
| 7. `SKILL.md` with Claude-only frontmatter keys under `.agents/skills` | **Not listed.** A skill that existed only under the project's `.agents/skills/` was not among the available skills; the same skill under `.claude/skills/` with another name was. | Listed and used: the model returned the token from the skill body. The skill was in the project's `.agents/skills/`. |
| 8. Hook that is not trusted | Does not apply. | **The hook did not run and the command ran.** `codex exec` printed nothing about the skipped hook. A `hooks.json` in a project that is not trusted is not loaded at all; there Codex prints that project configuration is disabled. |

Could not be run:

- Check 7 for `~/.agents/skills`, on either tool: the fixtures may not change anything outside a temporary directory. The project path was run in its place.
- Check 8 for a hook whose script changes after it was trusted: trust is given only in the interactive `/hooks` browser and is stored in the user's Codex home. The manual steps are in `tests/cross-tool/README.md`. #1078 settled the question from the source (X14).
- Windows: the fixtures are POSIX shell and were run on macOS only.

The Claude Code runs and Codex checks 2 and 3 were started through the `claude` and `codex` on `PATH`, which on the test machine are terminal wrapper scripts. The Codex wrapper adds `--dangerously-bypass-hook-trust`, the flag the runner passes in those checks anyway. Codex checks 5 to 8, and a repeat of checks 1 and 4, were started from the Codex binary directly.

### What the Results Mean for the Later Stages

No result overturns a design choice. Seven results confirm a choice or add a requirement to a stage:

| Result | Stage | Consequence |
|---|---|---|
| On Codex a hook that exits 2 without a reason lets the command run (check 2); Claude Code blocks it. | #1077 | A core guard must never exit 2 with empty stderr. A test calls each guard's block path and fails on an empty reason. |
| On Codex a JSON decision of `ask` lets the command run (check 3). | #1078 | Confirms the decision of the epic: the Codex adapter turns a verdict of "ask" into a block with a reason. Passing `ask` through would be an allow. |
| On Codex a hook that is not trusted is skipped without a message in `codex exec` (check 8). | #1078 | Guards that are installed but not trusted protect nothing, and a non-interactive run does not say so. The Codex `verify` step has to report hooks that await trust, and the install notes have to make the trust step part of the install. #1078 does both as far as the facts allow; see [Stage 4 Results](#stage-4-results). |
| A project's `.codex/` loads only when the project is trusted, and that trust cannot be given by a flag (checks 5, 8). | #1078 | A project-level Codex install needs `codex exec --trust` or the interactive prompt once per project. |
| `sandbox_mode = "read-only"` in an agent file does not stop the agent from writing (check 5). | #1081 | The six roles the Codex port marks read-only are not read-only there. Their generated instructions say so in the first line, as #1081 already plans, and `docs/guides/CODEX.md` lists them. |
| An unknown key makes Codex drop the whole agent role (check 6). | #1081 | The generator writes only keys Codex documents. A stray key does not degrade the role; it removes it, so CI has to load the generated files or check their keys. |
| Claude Code does not list a skill that exists only under `.agents/skills` (check 7). | #1080 | Confirms the copy of the shared skills to `~/.claude/skills/` and, in a project, to `.claude/skills/`. |

### Stage 4 Results

#1078 added the Codex target of the installers (`adapters/codex/hooks/`, `scripts/lib/codex-target.{sh,ps1}`; see [docs/guides/CODEX.md](../guides/CODEX.md)). The hand-made Codex port was never available, so its second part was done without it:

- The `config.toml` templates (`adapters/codex/config/`) and the command rules (`adapters/codex/rules/default.rules`) were written new, each key and rule checked against the Codex documentation and `codex-cli 0.172.0` rather than copied from the port. The installer writes them where no such file exists and keeps one that does ([Config Template and Command Rules](../guides/CODEX.md#config-template-and-command-rules)).
- The port's tests were not carried over. Their counterparts here are `tests/scripts/test_codex_config.py` (for `tests/config/validate_toml.py`), `tests/scripts/test-codex-rules.{sh,ps1}`, and the existing guard suites; the `sonar-fix` fixtures of the port were not compared.
- The comparison of the port's six guards with the core guards was **not run**. It is a tool, `tools/compare-codex-port.sh <port dir>`, that runs the port's guard scripts as black boxes on the command corpus of this repository's guard tests and lists every command the two sides judge differently. Once a port is on the machine, that one command produces the list the issue asks for, and each row still needs a decision ([Comparing a Hand-Made Port](../guides/CODEX.md#comparing-a-hand-made-port)).

The POSIX entry was registered as in the checks above (session flag, `--dangerously-bypass-hook-trust`, Codex CLI 0.172.0 started directly, macOS, 2026-12-02) and the model was asked to run one command in a temporary git project:

| Command | Core verdict | Result |
|---|---|---|
| `touch <project>/marker` | allow | Ran. |
| `touch <project>/marker; git push origin main` | block | Did not run. The model received `Command blocked by PreToolUse hook: Direct push to protected branch 'main' is blocked by branching policy. ... Command: <command>`. |
| `touch <project>/marker; git stash clear` | ask | Did not run. The tool error held `git stash clear permanently discards stashed changes. Confirm to proceed.` and the line the entry adds: the user has to run the command in their own terminal. |

Findings:

- U5 is settled from the `0.172.0` source, not by a run (X14): the trust hash covers the hook definition, not the script. The design choice that every reinstall changing a guard needs new trust was wrong. A guard script that changes keeps the trust and runs without a new review; only a change to the registration needs it. The installer and the guide say so, and [THREAT_MODEL.md](../THREAT_MODEL.md#appendix-a--command-guards-on-codex-cli) records that a changed script under `~/.codex/hooks/` is not reviewed by Codex.
- `verify` can report with certainty only that no trust record exists. Whether an existing record matches the current definition needs Codex's own TOML serialization and hash (`version_for_toml`), which `verify` does not reproduce, so it says it did not check and points to `/hooks`.
- The registration goes to an adapter-owned `hooks.json` in `$CODEX_HOME`, not to `config.toml`, because the installer does not write the user's `config.toml`. A `hooks.json` the installer did not write is kept, and the registration goes beside it with merge steps. The same rule now places `config.toml` (the template, only where none exists) and `rules/default.rules`; Codex itself edits both (trust records, allowed commands, X13), after which a reinstall keeps them and writes its version beside them.
- The installed `hooks.json`, the trust step and the Windows entry were not run against Codex. CI runs the Windows entry through `cmd.exe /C`, as Codex starts a hook there.

### Stage 5 Results

#1079 moved the always-on rules to `core/instructions/global.md.tmpl` and `core/instructions/project.md.tmpl` (`scripts/lib/shared-instructions.{sh,ps1}`; see [STRUCTURE.md](../guides/STRUCTURE.md#always-on-instructions)). The files are templates because the content-language phrase is rendered at install time, as before; the English renders are kept beside them as `global.md` and `project.md`, and `project/AGENTS.md` is the same text as `project.md`. A rule went to the shared text when it names no feature of one tool, and stayed with the Claude Code adapter when it does: the `gh` sandbox note, the skill aliases and routing, the conversation language, the `settings.json` attribution setting, the `permissions.allow` note of `environment.md`, and all of `session-resume.md`, which is about `.claude/resume.md` and the Read tool.

Claude Code 2.1.335 was started in print mode in a temporary HOME holding a fresh install, with an `InstructionsLoaded` hook passed through `--settings` (macOS, 2026-12-03). The session ended at the sign-in check, after the instruction files had loaded; no model was called. The hook reported `~/.agents/instructions.md` as a `User` file with `load_reason` `include` and `~/.claude/CLAUDE.md` as its parent, and the project `AGENTS.md` as a `Project` file included by the project `CLAUDE.md`; no approval was asked. Before the change the same run loaded `principles.md` and `branching-strategy.md` as rule files; after it they come through `AGENTS.md`, and the other files are the same. This adds a run to C5 for an import in `~/.claude/CLAUDE.md` and to C6 for `@AGENTS.md`.

How #1079 handles the Cowork case of C5: it does not. In a Cowork session an import in a user-scope file that resolves outside the working directory is skipped, and so is `~/.agents/instructions.md`. The imports `~/.claude/CLAUDE.md` had before, `@./commit-settings.md` and `@./conversation-language.md`, resolve to `~/.claude/` and are outside the working directory as well, so a Cowork session already loaded only `~/.claude/CLAUDE.md` itself; it now misses the shared invariants as it missed the commit and language rules. Not run: no Cowork session was available.

U4 stays open: Codex was not run. The Codex file is a rendered copy, which does not depend on the answer. The installed `~/.codex/AGENTS.md` was not loaded by Codex in this stage either; `tests/scripts/test-install-codex.{sh,ps1}` check the file and its ownership without Codex.

A consumer that mounts only `~/.claude` (claude-docker, [CLAUDE_DOCKER_CONTRACT.md](../CLAUDE_DOCKER_CONTRACT.md#shared-instructions-outside-claude)) does not see `~/.agents/instructions.md`, so Claude Code there cannot load the shared instructions. What it prints for an import whose file is missing was not checked.

### Stage 6 Results

#1080 moved 23 skills to `core/skills/<name>/`, one level deep: the 11 of `project/.claude/skills/` and 12 of `global/skills/_internal/` (`branch-cleanup`, `ci-fix`, `doc-index`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `preflight`, `research`, `risk-control`, `sonar-fix`, `traceability`). The seven that direct Claude Code features (`fleet-orchestrator`, `harness`, `issue-work`, `memory-review`, `pr-work`, `release`, `soup-inventory`) moved to `adapters/claude/skills/` unchanged. `tools/gen_skills.py` writes `global/skills/_internal/<name>/` and `project/.claude/skills/<name>/` back as byte-for-byte copies; CI runs it with `--check` (see [STRUCTURE.md](../guides/STRUCTURE.md#skills)). The installers copy the shared skills of each scope to `~/.agents/skills/` and to a project's `.agents/skills/` beside the instructions.

- The Claude Code copies stay where they were, `_internal/` included, and are not flattened to `~/.claude/skills/<name>/`. Under `_internal/` the keyword-aliased skills are not in Claude Code's `/` menu ([FEATURES.md](../guides/FEATURES.md)); a flat copy would have put twelve of them there, a change to Claude Code behavior that the stage does not ask for. The one-level rule holds for the shared tree, which is what Gemini CLI reads (G2). So the alias path in `global/CLAUDE.md` did not change. Flattening is one constant in the generator and the alias line, if it is wanted later.
- The 11 project skills and `doc-index` and `sonar-fix` needed no rewording. The other ten had 20 lines reworded: a question tool became "ask the user to choose", a subagent tool call "delegate each partition to its own general-purpose subagent", a `~/.claude/skills/_internal/<sibling>/` path the sibling's name with `../<sibling>/`, `/loop` "a loop that re-runs it", and the two `.claude/` paths of `implement-all-levels` the shared rule paths of #1082. The count of #1080 (Claude Code tool names, `~/.claude`, `CLAUDE.md`, `/loop`), widened to `.claude/`, is 0 for every `core/skills/` body; the generator rejects a body that names one, and `tests/scripts/test_gen_skills.py` counts again with the pattern of the issue. Frontmatter, `reference/` and `scripts/` were not reworded; `doc-review`, for one, still describes its team mode with Claude Code Agent Teams in `reference/team-mode.md`.
- For the 14 shared skills with `disable-model-invocation: true` the generator writes `agents/openai.yaml` with `policy.allow_implicit_invocation: false` (X12, read in the documentation again on 2026-12-03: implicit invocation off, `$<skill>` still works). It is left out of the Claude Code copies.
- A Claude-only install (`--type 3`, macOS, 2026-12-03, fresh clones in a temporary HOME) of the tree before and after the change listed the same 19 global and 11 project skill directories with the same `name:` fields and the same files; the ten reworded `SKILL.md` and `_policy.md` differ in content. The installed `~/.agents/skills/` holds the 12 global shared skills and the project `.agents/skills/` the 11 project ones.
- `--codex-only` still writes nothing under `~/.agents`, so it installs no skills; with `--codex` the global install writes them. #1083 installs the shared tree for a Codex-only install too.

Not run: no Codex or Claude Code session was started against the installed skills, so that Codex lists the twelve global skills from `~/.agents/skills/` (X1, check 7 ran a project path only) and honours `allow_implicit_invocation` is read, not observed. `research` names `_shared/invariants.md`, which is installed for Claude Code only. U11 stays open; the shared tree does not need the answer.

### Stage 7 Results

#1081 moved the nine roles to `core/agents/<name>.md` (`name`, `description`, `writes`, instructions) and their Claude Code settings to `adapters/claude/agents/<name>.yaml`. `tools/gen_agents.py` writes `project/.claude/agents/<name>.md` and `adapters/codex/agents/<name>.toml`, and CI runs it with `--check`. The installers did not copy the Codex files; #1083 does, to `~/.codex/agents/`.

- The tool settings sit in the adapter, not beside the role in `core/agents/`, because the table above keeps tool settings out of `core/agents/`.
- The Claude Code file cannot carry the source note on its first line, which has to be `---`. The note is a YAML comment on line 2; it is the only difference from the files before the move. Claude Code 2.1.334 listed the nine roles with the same descriptions and tools with and without that line (print mode, macOS, 2026-12-03).
- The Codex file holds only `name`, `description` and `developer_instructions` (check 6). It has no `sandbox_mode`: the key does not limit the agent (X10, check 5), so the six roles with `writes: false` start their instructions with a line saying that Codex does not enforce it. [docs/guides/CODEX.md](../guides/CODEX.md#agent-roles) lists them. Codex CLI 0.172.0 accepted the nine files declared with `-c agents.<name>.config_file=...` and offered all nine as agent types (macOS, 2026-12-03); no role was spawned.
- The roles of the hand-made Codex port were not compared; the port was not available.

### Stage 8 Results

#1082 moved the 21 path-scoped rules of `project/.claude/rules/` to `core/rules/<area>/` and the 29 documents of `project/.claude/reference/` to `core/rules/reference/`; none was merged or dropped, and no text changed. `tools/gen_rules.py` writes `project/.claude/rules/` and `project/.claude/reference/` back as byte-for-byte copies and the section Rules Read on Demand of `core/instructions/project.md.tmpl` (and its English renders) from the same `paths:`; CI runs it with `--check` (see [STRUCTURE.md](../guides/STRUCTURE.md#rules-read-on-demand)). The installers copy `core/rules/` to `~/.agents/rules/` and to a project's `.agents/rules/` beside the instructions that name it.

- The `paths:` and `alwaysApply:` frontmatter stays in the shared file. The table is built from it, the Claude Code copy is then the same bytes, and a tool without path triggers reads a few lines of YAML as text (C3, X2 and G3 say the same of skill frontmatter; for a rule nothing parses it).
- The three always-on rules that #1079 left with the Claude Code adapter (`core/communication.md` with its template, `core/environment.md`, `workflow/session-resume.md`) are not in `core/rules/`, whose rules are path-scoped by definition (C8: a rule without `paths` loads at launch). They moved to `adapters/claude/rules/`, and the generator copies them into `project/.claude/rules/`.
- The list of reference documents moved from `project/CLAUDE.md` to the project instructions, under Reference Documents, so every tool sees it. The project `AGENTS.md` grew from about 5.0 KB to 11.4 KB; the global and project text together stay under the 32 KiB of X8 for every content-language policy.

Claude Code 2.1.335 was started in print mode in a temporary HOME holding a fresh install (`--type 3`) of the tree before and after the change, with an `InstructionsLoaded` hook passed through `--settings` (macOS, 2026-12-03). The session ended at the sign-in check; no model was called. Both runs loaded the same nine files: `~/.claude/CLAUDE.md` with its three imports, the project `CLAUDE.md` with `AGENTS.md`, and the three always-on rules. No file under `.agents/rules/` was loaded at launch, though the second install had written 50 of them there, and the installed `.claude/rules/` and `.claude/reference/` were identical to the first install's. This adds a run to C8 for a rule directory other than `.claude/rules/`. A path-scoped rule loading on a matching file needs a model turn and was not run; the files and their frontmatter did not change.

Not run: Codex was not started. Whether a Codex session reads a rule named in the table when the work matches is model behavior, not a tool fact, and running Codex would have written session state under the user's `~/.codex`.

### Stage 9 Results

#1083 made the tools of an install a choice: `--tools claude,codex` for `scripts/install.sh` and `bootstrap.sh`, `-Tools` for `scripts/install.ps1` and `scripts/verify.ps1`, `INSTALL_TOOLS` for all of them, and `--uninstall <tool>` (`UNINSTALL_TOOL`) to remove one. [docs/install.md](../install.md#tool-selection) has the rules; this section records the choices.

- The shared tree (`instructions.md`, `rules/`, `skills/`) is installed for every selection by the one function that wrote it before (`install_shared_instructions`, `Install-SharedInstructions`), under its own manifest `~/.agents/.install-manifest.json`. Because no other code writes `~/.agents`, pruning every key that the current source does not produce removes nothing another selection installed. A file edited there is kept, as before, and now named after the run and reported as `DIFF` by `verify`.
- `--codex-only` now writes the shared tree. The issue asks to "install the shared tree once and each chosen tool's adapter on top of it", and Codex reads `~/.agents/skills/` (X1); before, a Codex-only install had no skills or rules. The test `codex-only install writes no ~/.agents` of #1078 was turned into the opposite check for this reason.
- The default is the tools found on the machine (the command on `PATH`, or the tool's install manifest), else `claude`. The issue asks for it, and it changes an unattended install on a machine with Codex CLI: that install now also writes `~/.codex`. `CHANGELOG.md` and the installation guides say so; `--tools claude` keeps the old result. There is no prompt, so an interactive install asks no new question.
- A Codex-only run renders the shared tree for the content-language policy that a Claude Code install recorded in `~/.claude/settings.json`, when there is one and `CONTENT_LANGUAGE` is unset. Rendering it for the default instead would have re-written the file `~/.claude/CLAUDE.md` imports.
- The Codex adapter now copies the nine agent roles to `~/.codex/agents/` and tracks them in its manifest.
- `verify` checks the shared tree once and each selected adapter, and prints one count line per part. The repository and `~/.claude` checks run only with `claude`.
- Uninstall goes by the manifest of the tool: unedited tracked files are deleted, edited ones kept and named. It never touches `~/.agents`. For Claude Code, `settings.json`, which has no manifest key and registers the removed hooks, is moved to `settings.json.uninstalled`.
- The guards stay per tool: `~/.claude/hooks/guards/`, which the Claude Code entries source and `settings.json` reaches through those entries, and `~/.codex/hooks/guards/`. Moving them to `~/.agents/guards/`, as the table above planned, would change the hook paths Claude Code runs, the dual-variant contract of [CLAUDE_DOCKER_CONTRACT.md](../CLAUDE_DOCKER_CONTRACT.md) and the `verify` checks, for no change in behavior; a third copy in `~/.agents` that no hook reads would only drift. Both copies come from `core/guards/`, so the source is still one.
- `_shared/invariants.md`, which `research` names, is still installed for Claude Code only. It names `~/.claude` paths, which a file in the shared tree may not.
- U10 was not settled: the installers copy and do not link, so they do not depend on the answer.

Checked with `tests/scripts/test-install-tools.sh` and `tests/scripts/test-install-tools.ps1` (macOS, scratch HOMEs, 2026-12-04): `--tools claude` on an empty HOME passes `verify`; `--tools claude,codex` writes the same files outside `~/.agents` and `~/.codex` as `--tools claude`; an edited file under `~/.agents` survives a reinstall and is named; uninstalling either tool leaves `~/.agents` and the other tool byte for byte. Not run: no Claude Code or Codex session was started against the installed tree, and the PowerShell suite ran on macOS only, where `verify.ps1` compares `settings.json` with the Windows profile and reports a difference in `permissions` that the code before #1083 reports too.

### Rename Results

#1085 renamed the repository to `common_harness` (`kcenon/common_harness`), the name the owner chose, and the plugins to `common-harness` and `common-harness-lite`. The plugin names use a hyphen: `scripts/schemas/plugin-json.schema.json` allows only lowercase letters, digits and hyphens, and `claude plugin validate` (Claude Code 2.1.336) warns that an underscore name fails the Claude.ai marketplace sync. The marketplace name `kcenon-plugins` stays. Every URL and `owner/repo` reference outside dated changelog entries and the migration note names the new repository; prose that describes the past keeps the old name. Identifiers that an existing install holds on disk or in its environment keep the old name: the `.claude-config` suffix of the files the Codex target writes beside, the merge marker of the git hooks, the `~/claude_config_backup` clone directory, and `CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE`. [docs/install.md](../install.md#repository-rename) lists them with the reason for each, the migration steps for a plugin installed under the old name, and the changes the repositories that use this one need. The rename on GitHub itself is done after the pull request is merged; GitHub then redirects the old URL.

With this stage the epic is complete. What stays open is the comparison of a hand-made Codex port with the core guards (Stage 4), which needs a port on the machine.

## Claude-Bound Skills

#1084 decides what happens to the seven skills #1080 left in `adapters/claude/skills/`. It is a recommendation recorded as a decision: the owner can overturn any row in review. No skill file changed, and no tool was run for it; every "Codex equivalent" below comes from a fact, a run or a document already in this repository.

How the features were found: the `SKILL.md`, `reference/` and `scripts/` files of each skill were searched with the patterns `tools/gen_skills.py` rejects in a shared body (`CLAUDE_ONLY_REFERENCES`) and for the features those patterns do not name (memory, hooks, sandbox, session restart, agent files). A feature that only a comment or a loop-safety note mentions is listed but does not decide anything.

### Feature Table

"Not verified" means no fact, run or document in this repository says whether Codex has the feature. It is not a claim that Codex lacks it. For the decisions, a feature that is not verified counts as missing, as the rule under [Not Verified](#not-verified) asks.

| ID | Claude Code feature | Used by | Codex equivalent | Source |
|---|---|---|---|---|
| F1 | A one-shot subagent per work item (`Agent` with `subagent_type: general-purpose`, a model per call) | `issue-work`, `pr-work` (batch mode, default), `fleet-orchestrator` (workers), `harness` (the orchestrators it writes) | partly | A Codex subagent ran and wrote a file (Run Results, check 5); Codex offered nine generated roles as agent types, none spawned (Stage 7 Results); X9, X10. A built-in general-purpose type and a model per call were not observed. |
| F2 | A background subagent polled without blocking (`Agent` with `run_in_background`, `TaskOutput(block=false)`) | `fleet-orchestrator` | not verified | No fact or run covers background subagents on Codex. |
| F3 | A message to a running agent (`SendMessage`) | `harness`, the `team-mode.md` of `issue-work`, `pr-work`, `release` | not verified | No fact or run covers it. |
| F4 | Agent Teams: `TeamCreate`, `TeamDelete` and the shared task list (`TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`), behind `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` | `harness`, the `team-mode.md` of `issue-work`, `pr-work`, `release`; cleanup lines in their `batch-mode.md` | not verified | No fact or run covers it. |
| F5 | A shell command in the background (`run_in_background` on `Bash`) for builds and the CI watch | `issue-work`, `pr-work` (`reference/build-verification.md`) | not verified | No fact or run covers it. The skills already allow the same wait in the foreground. |
| F6 | A choice tool (`AskUserQuestion`) for the solo/team choice and the batch gate | `issue-work`, `pr-work`, `release` | not verified | No fact or run covers it. Since #1080 the shared skills ask in the conversation instead (Stage 6 Results), which needs no tool feature. |
| F7 | `/loop` | all but `harness` and `fleet-orchestrator` | not verified | Named only in the loop-safety note; no step uses it. |
| F8 | The instruction file: the `gh` invariant "in `~/.claude/CLAUDE.md`"; in `memory-review` the keyword alias of `global/CLAUDE.md` | `issue-work`, `pr-work`, `release`, `memory-review` | partly | The shared invariants reach Codex in `~/.codex/AGENTS.md` (X7, Stage 5 Results). The `gh` sandbox note and the skill aliases stayed with the Claude Code adapter (Stage 5 Results). |
| F9 | A sibling skill named by `~/.claude/skills/_internal/<name>/` | `soup-inventory`, `issue-work`, `pr-work`, `release` | yes for a shared sibling, no for a Claude-only one | A shared sibling is named by `../<name>/` and installed to `~/.agents/skills/` (X1, Stage 6 Results). A Claude-only sibling is not installed for Codex (`docs/guides/CODEX.md`, Skills). |
| F10 | The reanchoring block from `~/.claude/skills/_internal/_shared/invariants.md` | `issue-work`, `pr-work`, `release`, `fleet-orchestrator` | no | The file is installed for Claude Code only (`docs/guides/CODEX.md`, Skills, on `research`). This is an install gap, not a tool limit. |
| F11 | A session restart through `.claude/resume.md` (`--auto-restart`) | `issue-work`, `pr-work` | no | The resume rule (`session-resume.md`) stayed with the Claude Code adapter (Stage 5 and Stage 8 Results). Whether Codex can resume a session from a file is not verified. |
| F12 | The Claude Code sandbox: `gh` runs outside it through `sandbox.excludedCommands` | `pr-work` | not verified | `docs/THREAT_MODEL.md` covers what the guards see on Codex, not how Codex sandboxes `gh`. |
| F13 | Claude Code auto-memory and its synced store `~/.claude/memory-shared/` | `memory-review` | not verified | `docs/MEMORY_SYNC.md`: the store holds Claude Code's auto-memory. No document in this repository describes a Codex memory. |
| F14 | Agent definition files `.claude/agents/<name>.md` with frontmatter (`tools`, `model`, `permissionMode`, `memory`, `hooks`, `isolation`, `background` and others) | `harness` | partly | A Codex agent is a TOML file with `name`, `description` and `developer_instructions` (X9); an unknown key drops the role (check 6); `sandbox_mode` does not limit it (X10, check 5). The other fields have no counterpart in the file (`docs/guides/CODEX.md`, Agent Roles). |
| F15 | Agent memory directories (`.claude/agent-memory/`, `~/.claude/agent-memory/`) | `harness` | not verified | No fact or run covers it. |
| F16 | Skills under `.claude/skills/` | `harness` (writes them) | yes, at another path | Codex reads `.agents/skills/` (X1, check 7); Claude Code does not (C4, check 7). |
| F17 | Claude-only frontmatter keys (`allowed-tools`, `disallowed-tools`, `context: fork`) | all seven | not needed | Codex drops a key it does not know (X2, check 7). |

The `hooks` that `pr-work` and `release` name are this repository's git hooks and its `hooks` version track, the `hook` of `harness/reference/qa-agent-guide.md` is a front-end hook, and the scripts of `issue-work` run only `git`, `jq` and `mkdir`; none is a Claude Code feature. `fleet-orchestrator` reads agent Markdown under `--agents-dir` as data, which needs no tool feature either.

### References per Skill

Counted with `CLAUDE_ONLY_REFERENCES` of `tools/gen_skills.py` on 5ce9265; it matches `.claude/` as well as `~/.claude/`, so `harness` counts 23 where the text of #1084 said at most 19. The lines are the lines a rewrite has to touch at least.

| Skill | `SKILL.md` (lines) | References (lines) | Other files | Lines with a reference outside `SKILL.md` |
|---|---|---|---|---|
| `memory-review` | 317 | 19 (19) | none | 0 |
| `harness` | 300 | 23 (18) | 9 reference files, 3031 lines | 95, in 4 files |
| `issue-work` | 763 | 15 (14) | 6 reference files, 10 scripts, 6434 lines | 42, in 3 files; the scripts have none |
| `fleet-orchestrator` | 500 | 16 (14) | 2 reference files, 537 lines | 3, in 1 file |
| `pr-work` | 797 | 9 (8) | 7 reference files, 1367 lines | 43, in 5 files |
| `release` | 555 | 7 (6) | 2 reference files, 212 lines | 14, in 1 file |
| `soup-inventory` | 341 | 6 (6) | 3 reference files, 619 lines | 0 |

### Decisions

| Skill | Choice | Reason in short | Follow-up |
|---|---|---|---|
| `soup-inventory` | 1. rewrite and move to `core/skills/` | Only F7, F9 and F17; six lines, every sibling it names is shared | #1100, done: the skill is in `core/skills/soup-inventory/` |
| `issue-work` | 2. split | The solo and batch workflows need F1 at most, with `--inline` as the fallback; team mode (F3, F4) and `--auto-restart` (F11) stay Claude-only | #1101, done: the workflow is in `core/skills/issue-work/`, the Claude Code part in `adapters/claude/skills/issue-work/` (see [Claude Code Part of a Split Skill](#claude-code-part-of-a-split-skill)) |
| `pr-work` | 2. split | As `issue-work`; also F12 in one paragraph | #1102, done: the workflow is in `core/skills/pr-work/`, the Claude Code part in `adapters/claude/skills/pr-work/` (see [Claude Code Part of a Split Skill](#claude-code-part-of-a-split-skill)) |
| `release` | 2. split | The solo flow is `git` and `gh`; team mode (F3, F4) stays Claude-only | #1103, done: the workflow is in `core/skills/release/`, the Claude Code part in `adapters/claude/skills/release/` (see [Claude Code Part of a Split Skill](#claude-code-part-of-a-split-skill)) |
| `fleet-orchestrator` | 3. Claude-only | Its core is F2, which is not verified on Codex | none |
| `harness` | 3. Claude-only | What it writes is Claude Code configuration (F14 to F16) | none |
| `memory-review` | 3. Claude-only | What it reviews is Claude Code memory (F13) | none |

**`soup-inventory`: rewrite.** The workflow reads lockfiles and writes `soup.yaml`; nothing in it depends on a tool. Its six references are five `~/.claude/skills/_internal/` paths to `evidence-pack`, `traceability` and `risk-control`, which are all in `core/skills/` since #1080 (F9: yes), and `/loop` in the loop-safety note (F7). The three reference files have none. The cost is six lines in `SKILL.md`, so the skill moves to `core/skills/` as it is and becomes available on Codex. The decision is firm.

**`issue-work`: split.** The solo workflow is `gh`, `git` and the ten scripts, which name no Claude Code feature; `SKILL.md` calls them by their `~/.claude/skills/_internal/issue-work/` path, which becomes a path relative to the skill, as `preflight` does. What ties it to Claude Code is optional: team mode (F3, F4, all in `reference/team-mode.md` and `--team`), `--auto-restart` (F11), the background build (F5, already optional) and the choice tool (F6, replaceable by a question in the conversation as in #1080). Batch mode delegates each item to a subagent by default (F1, partly on Codex) and has `--inline` for a tool without one. So the workflow moves to `core/skills/` with neutral wording and the team mode, its cleanup lines and the restart stay in a short Claude Code part. The cost is 14 lines of `SKILL.md`, 25 of `reference/batch-mode.md` and one of `reference/error-handling.md`; `reference/team-mode.md` (16 lines with a reference) moves as it is. The split needs a place for the Claude part: `tools/gen_skills.py` rejects a name that is in both source trees, so the follow-up decides between an overlay in the generator and the precedent of `doc-review`, whose `reference/team-mode.md` describes Agent Teams from inside `core/skills/`. Weak point: that batch delegation works on Codex rests on one check with a custom role (check 5), not on a run of this skill.

**`pr-work`: split.** The same structure as `issue-work`: a solo and batch workflow over `gh` and `git`, an optional team mode (F3, F4), `--auto-restart` (F11) and the background watch of `reference/build-verification.md` (F5). In addition one paragraph explains the Claude Code sandbox exception for `gh` (F12), which belongs in the Claude part. The cost is 8 lines of `SKILL.md` and 28 in four reference files; `reference/team-mode.md` (15) moves as it is. `release` and `ci-fix` name parts of `pr-work`, so its paths change with the split. Weak point as for `issue-work`.

**`release`: split.** The solo flow bumps a version file, writes the changelog, tags and opens the release with `git` and `gh`. Its six reference lines are the choice tool (F6), the `gh` invariant in `~/.claude/CLAUDE.md` (F8), two paths into `pr-work` (F9), `_shared/invariants.md` (F10) and `/loop` (F7). Team mode is all in `reference/team-mode.md` (14 lines, F3, F4). The cost is small, but the sibling paths point into `pr-work`, so this follow-up comes after the `pr-work` one. The skill is written for this repository's version tracks; that does not depend on a tool and does not change the choice. The reanchoring block (F10) has nothing to read on Codex until `_shared/invariants.md` is installed for it; that gap is shared with `research` and is not this skill's to close.

**`fleet-orchestrator`: Claude-only.** The skill is a supervisor that starts one background worker per repository and polls them without blocking (`Agent(..., run_in_background=true)`, `TaskOutput(block=false)`, F2) while it renders a status table from a `flock` manifest. Without background workers it is `issue-work` run once per repository, which needs no separate skill. F2 is not verified on Codex, and check 5 shows one subagent that ran, not several in parallel or a poll. The reference count is low (17 lines), but a rewrite would replace the polling loop, the core of the skill, not reword it. Weak point: this rests on missing evidence, not on evidence that Codex lacks the feature. If a recorded run shows parallel background subagents with a status poll on Codex, the manifest and `flock` parts are tool-neutral and the decision should be revisited.

**`harness`: Claude-only.** The skill designs agent teams and writes them as Claude Code configuration: agent files under `.claude/agents/` with Claude Code frontmatter (F14), agent memory (F15), skills under `.claude/skills/` (F16) and orchestrators built on Agent Teams and messages (F3, F4). A Codex agent file holds three keys and loses the role on any other (check 6), so the output itself would have to change, not only the wording. It is the most expensive of the seven: 18 lines of `SKILL.md` and 95 in four of nine reference files, 3331 lines in all. Four reference files (`skill-writing-guide.md`, `skill-testing-guide.md`, `long-running-harness-guide.md`, `verification-contract.md`) are about design, not Claude Code; they could become a shared skill later, but no workflow of this repository needs that on Codex now, so no follow-up is opened.

**`memory-review`: Claude-only.** The skill walks the entries of an audit report of `~/.claude/memory-shared/` and calls the memory-sync scripts installed there. That store holds Claude Code's auto-memory (`docs/MEMORY_SYNC.md`); nothing in this repository describes a Codex memory (F13). Rewording its 19 lines would leave a Codex session with nothing to review. The decision is firm while memory sync covers Claude Code only.

### Claude Code Part of a Split Skill

#1101 chose the overlay of the two places the `issue-work` paragraph above names. The Claude Code part of a split skill is `adapters/claude/skills/<name>/` with the name of a shared skill and no `SKILL.md`. `tools/gen_skills.py` adds its files to the Claude Code copy of `<name>` (`global/skills/_internal/<name>/`, or `project/.claude/skills/<name>/` for a project skill) and to nothing else, so `core/skills/<name>/` and `~/.agents/skills/<name>/` hold no Claude-only text. The generator rejects an overlay that holds a `SKILL.md` at any depth, and an overlay file whose path, or a parent of whose path, is a file of the shared skill: the part only adds files, so every shared file reads the same in both copies. A directory without `SKILL.md` whose name no shared skill has is rejected as before. The `doc-review` precedent was not taken because it would have put Agent Teams text in the tree Codex reads.

The generator does not assemble `SKILL.md`. The shared body names each Claude Code file by its path relative to the skill and says what happens where the file is absent: team mode is `reference/team-mode.md`, without which `--team` runs solo mode with a notice; the restart is `reference/auto-restart.md`, without which `--auto-restart` is ignored with a notice and the interactive gate runs, and the batch resume state is printed instead of written. So each copy is the shared files plus whole files, and a line of the Claude Code copy is a line of exactly one source.

For `issue-work` the part holds `reference/team-mode.md`, unchanged, and `reference/auto-restart.md`, which holds the `.claude/resume.md` path, the resume hint and the paragraphs on `--auto-restart` moved from `reference/batch-mode.md`. In the shared files 14 lines of `SKILL.md`, 25 of `reference/batch-mode.md` and one of `reference/error-handling.md` that matched `CLAUDE_ONLY_REFERENCES` were reworded, together with the lines that name the general-purpose subagent type, the Agent Teams setting and the fallbacks above. The scripts and their tests did not change; the tests read the Claude Code copy, whose path did not change. `release` (#1103) uses the same mechanism. Not run: the skill in a Codex session, or end to end in Claude Code.

For `pr-work` (#1102) the part holds `reference/team-mode.md`, unchanged, `reference/auto-restart.md`, built as for `issue-work`, and `reference/gh-sandbox.md`, the paragraph of Step 8 on how `gh` runs outside the Claude Code sandbox through `sandbox.excludedCommands` (F12). The shared Step 8 names that file and, without it, follows the `gh` invariant of the tool's instruction file. In the shared files 8 lines of `SKILL.md` and 28 of `reference/batch-mode.md`, `reference/build-verification.md`, `reference/error-handling.md` and `reference/evidence-attachment-policy.md` that matched `CLAUDE_ONLY_REFERENCES` were reworded or moved, together with the lines that name the general-purpose subagent type, the Agent Teams setting and the fallbacks above; the background build and CI watch of `reference/build-verification.md` (F5) now run in the background when the tool can, otherwise in the foreground. The sibling skills `ci-fix`, `issue-create` and `evidence-pack` are named by `../<name>/`, which resolves in both copies. `reference/build-verification.md` keeps its Claude Code path, `~/.claude/skills/_internal/pr-work/reference/build-verification.md`, which `global/CLAUDE.md` and the CI resilience rule name (`release` too, until #1103). Not run: the skill in a Codex session, or end to end in Claude Code.

For `release` (#1103) the part holds `reference/team-mode.md` only, unchanged; the skill has no `--auto-restart` and no sandbox note. In the shared files the 6 lines of `SKILL.md` that matched `CLAUDE_ONLY_REFERENCES` were reworded as above: the choice tool (F6) is "ask the user to choose", the `gh` invariant (F8) is that of the tool's instruction file, where it has one, the two paths into `pr-work` (F9) are `../pr-work/`, the reanchoring block (F10) names `_shared/invariants.md` as `research` does and has nothing to read on Codex, and `/loop` (F7) is "a loop that re-runs it". The Agent Teams row of `reference/error-handling.md` and the lines on `--team` now say that without `reference/team-mode.md` the release runs in solo mode with a notice. The version tracks of this repository, which the skill is written for, are unchanged. This completes the four follow-up issues of #1084 (#1100 to #1103). Not run: the skill in a Codex session, or end to end in Claude Code.

## Not Verified

Each item names the stage that settles it. Until then, no later stage may rely on the item being true. U1 to U3 and U6 to U8 were settled by the runs of #1076 and are now rows of [Run Results](#run-results); U5 was settled by #1078 from the source and is now X14. The remaining IDs keep their numbers.

| ID | Open question | Why it is open | Settled by |
|---|---|---|---|
| U4 | Does Codex expand an import inside `AGENTS.md`, and does it read a global file outside its home directory? | Neither is stated in the documentation or the source that was read. | #1079, which builds the Codex file as a copy and so does not depend on the answer; it records what it finds |
| U9 | Do the facts that were only read hold for the installed versions? | Sources were not pinned to a release, and Codex `0.173.0` changed hook failure handling (`onFailure`). The facts marked "run" were observed on Claude Code 2.1.334 and Codex CLI 0.172.0; the others were not. | The stage that relies on the fact; a tool upgrade repeats the runs in `tests/cross-tool/` |
| U10 | Does a file link under `~/.agents` need developer mode or elevation on Windows? | No source was read for this table. #1083 copies and does not link, so it does not depend on the answer. | A stage that wants links |
| U11 | How deep does Codex search inside a `.agents/skills` directory? | Not found in the documentation or the source that was read. Check 7 showed that a skill one level deep is listed, which is all the shared tree needs (G2). | #1080, only if a deeper layout is ever wanted |

## Decisions Taken with the Epic

- The existing repository is restructured in place; it is not replaced by a new one.
- A guard verdict of "ask" becomes a block with a reason on a tool whose hooks cannot ask. X6 is the reason for Codex; #1078 confirms the decision in review.
- A Gemini CLI or Antigravity adapter is out of scope. The layout leaves room for one; it is built when a tool is chosen.
- Rewriting the skills that direct Claude Code features is out of scope. #1084 decided which get a follow-up issue; see [Claude-Bound Skills](#claude-bound-skills).

## Rules for Every Stage

- Claude Code behavior does not change unless the stage says so, and the existing tests are the proof.
- Each pull request updates the documents its issue lists, adds a `CHANGELOG.md` entry, and runs `scripts/refresh-doc-index.sh`.
- A stage that settles an item under "Not Verified" moves it to the fact table with the mark **run**, the tool version and the date, or records that the design was wrong and which stage that affects.
