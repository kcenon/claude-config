---
status: Active
audience: maintainer
last_reviewed: 2026-12-02
supersedes: []
superseded_by: null
---

# Design: Tool-Neutral Layout

> **Status**: accepted with epic #1074; no file has moved yet
> **Audience**: claude-config maintainers
> **Tracks**: [#1074](https://github.com/kcenon/claude-config/issues/1074)

This repository targets Claude Code only. The Codex and Gemini CLI setups are separate hand-made ports kept outside it, and they have drifted from it. The epic restructures the repository in place so that one tool-neutral source feeds every coding agent through a thin adapter per tool.

This document records the target layout, the order of the work, and the tool facts each choice rests on. A later pull request that makes one of these choices links here for the reason. When a tool changes, this is the page to correct.

Nothing in the fact table has been run. Every fact was read from documentation or source on the date shown. [#1076](https://github.com/kcenon/claude-config/issues/1076) runs the tools and replaces "read" with "run" where it can.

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
| `tools/` | Scripts that build the installed form, install it and verify it | |

The existing paths (`global/`, `project/`, `plugin/`) keep working until the stage that moves them. No stage renames everything at once.

## Installed Locations

| Artifact | Shared location | Claude Code | Codex |
|---|---|---|---|
| Global instructions | `~/.agents/instructions.md` | imported by `~/.claude/CLAUDE.md` | copied into `~/.codex/AGENTS.md` |
| Project instructions | `AGENTS.md` in the repository | `CLAUDE.md` imports `@AGENTS.md` | read directly |
| Skills | `~/.agents/skills/` | copied to `~/.claude/skills/` | read directly |
| On-demand rules | `~/.agents/rules/` | named by path; also installed to `.claude/rules/` with `paths:` | named by path |
| Guard scripts | `~/.agents/guards/` | registered in `settings.json` | registered in `hooks.json` or the `[hooks]` table |
| Agent definitions | none | generated Markdown | generated TOML |
| Permissions, approvals, model | none | per tool | per tool |

Install-time namespaces stay apart: Claude Code files go to `~/.claude` and `.claude`, Codex files to `~/.codex` and `.codex`, shared files to `~/.agents` and `.agents`.

## Stage Order

Each stage is its own issue and pull request, and each leaves the repository installable.

| Stage | Issue | Change | Depends on | State |
|---|---|---|---|---|
| 1 | #1075 | Record the layout and the tool facts behind it | - | this document |
| 2 | #1076 | Verify those facts by running each tool | #1075 | open |
| 3 | #1077 | Separate guard verdicts from tool input and output | #1076 | open |
| 4 | #1078 | Add a Codex adapter that registers the shared guards | #1077 | open |
| 5 | #1079 | Build each tool's entry file from one source of instructions | #1075 | open |
| 6 | #1080 | Move tool-neutral skills to a flat shared tree | #1075 | open |
| 7 | #1081 | Generate agent definitions per tool from one role file | #1076 | open |
| 8 | #1082 | Move rules and references to the shared tree with a routing table | #1079 | open |
| 9 | #1083 | Install the shared tree once and an adapter per chosen tool | #1077, #1079, #1080, #1081, #1082 | open |
| decision | #1084 | Decide the fate of the seven Claude-bound skills | #1080 | open |
| last | #1085 | Rename the repository to a tool-neutral name | #1083 | open |

Stages 3 and 4 come first after the groundwork because the guards are where the ports differ most. Stages 5, 6 and 7 do not depend on each other.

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
| A reinstall that changes a guard needs the hook trusted again on Codex | X11: Codex records trust against a hook's hash. What the hash covers is not verified (U5). |
| A neutral source with adapters, not one port per tool | G6: Gemini CLI stopped serving part of its users in favour of a successor. A setup tied to one tool has to be rebuilt each time. |

## Tool Facts

Mark: **read (doc)** means read in the tool's documentation; **read (source)** means read in the tool's source and not stated in the documentation that was read. No fact is marked **run** yet.

Source links to GitHub name the `main` branch as it was on the read date. They are not pinned to a release. The Codex documentation and `main` were read on the day `0.173.0` was the newest stable release; the test machine has `codex-cli 0.172.0`. The Claude Code pages are the `.md` form of the documentation pages. `developers.openai.com/codex/*` redirects to `learn.chatgpt.com/docs/*`; the links below are the redirect targets.

### Claude Code

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| C1 | A `PreToolUse` hook that exits 2 blocks the tool call, and Claude receives the hook's stderr as the tool's error. When the hook also prints a JSON block decision, that decision's reason is used instead. | <https://code.claude.com/docs/en/hooks.md> | 2026-12-02 | read (doc) |
| C2 | Hook input carries `cwd` and `hook_event_name` on every event, and `tool_name` and `tool_input` (`tool_input.command` for `Bash`) on tool events. `hookSpecificOutput.permissionDecision` takes `allow`, `deny`, `ask` and `defer`. | <https://code.claude.com/docs/en/hooks.md> | 2026-12-02 | read (doc) |
| C3 | Claude Code ignores a `SKILL.md` frontmatter field it does not recognize, without reporting an error. Packaging or uploading a skill under the Agent Skills specification is stricter and fails on such a field. | <https://code.claude.com/docs/en/skills.md> | 2026-12-02 | read (doc) |
| C4 | The documented skill locations are `~/.claude/skills/<name>/SKILL.md`, `.claude/skills/<name>/SKILL.md`, the same under a managed settings directory, a subdirectory or an `--add-dir` directory, and a plugin's `skills/`. The page does not mention `.agents/skills`. | <https://code.claude.com/docs/en/skills.md> | 2026-12-02 | read (doc) |
| C5 | `CLAUDE.md` can import a file from the home directory with `@~/...`. An import in a project file that resolves outside the working directory needs a one-time approval per project. Imports in user-scope files such as `~/.claude/CLAUDE.md` load without the dialog. In a Cowork session on the desktop, an import in a user-scope file that resolves outside the working directory is skipped, so the import of `~/.agents/instructions.md` does not load there; #1079 says how it handles that. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |
| C6 | Claude Code v2.1.277 or later reads `AGENTS.md` as project instructions, by default only when no `CLAUDE.md` exists in the working directory or above it. With both present it reads `CLAUDE.md` only, unless `CLAUDE.md` imports `AGENTS.md`. A `CLAUDE.local.md` counts as a `CLAUDE.md` for this rule; `~/.claude/CLAUDE.md` does not. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |
| C7 | A subagent is a Markdown file with YAML frontmatter under `.claude/agents/` or `~/.claude/agents/`. Only `name` and `description` are required. | <https://code.claude.com/docs/en/sub-agents.md> | 2026-12-02 | read (doc) |
| C8 | A rule under `.claude/rules/` with a `paths` field applies only when Claude works with a matching file. A rule without `paths` loads at launch. `paths` is the only field Claude Code reads from a rule; when the frontmatter does not parse, the rule loads as if it had no `paths`. | <https://code.claude.com/docs/en/memory.md> | 2026-12-02 | read (doc) |

### Codex CLI

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| X1 | Codex reads skills from `$HOME/.agents/skills` and from `.agents/skills` in every directory from the working directory up to the repository root. | <https://learn.chatgpt.com/docs/build-skills> | 2026-12-02 | read (doc) |
| X2 | The frontmatter struct of a skill declares `name`, `description` and `metadata` and does not deny unknown fields, so another key is dropped by the parser. This is an inference from the struct; the documentation does not say it. An empty `description` is an error. | [`codex-rs/skills/src/parser.rs`](https://github.com/openai/codex/blob/main/codex-rs/skills/src/parser.rs) | 2026-12-02 | read (source) |
| X3 | A hook receives one JSON object on stdin with `hook_event_name` and `cwd`, and for a tool event `tool_name` and `tool_input`; a shell command is in `tool_input.command`. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc) |
| X4 | Hooks are registered in `hooks.json` or inline under `[hooks]` in `config.toml`, in the system, user (`$CODEX_HOME`, default `~/.codex`) and trusted project layers. A `PreToolUse` hook can block with exit code 2 and the reason on stderr. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc) |
| X5 | A `PreToolUse` hook that exits 2 with empty stderr does not block: the hook run is marked failed with "exited with code 2 but did not write a blocking reason to stderr". | [`codex-rs/hooks/src/events/pre_tool_use.rs`](https://github.com/openai/codex/blob/main/codex-rs/hooks/src/events/pre_tool_use.rs) | 2026-12-02 | read (source) |
| X6 | `permissionDecision: "deny"` blocks the tool call. `"ask"` is parsed but not supported: Codex marks the hook run as failed and continues the tool call. `"allow"` is supported only together with a changed input. | <https://learn.chatgpt.com/docs/hooks>; the same in `pre_tool_use.rs` | 2026-12-02 | read (doc) |
| X7 | Codex reads global instructions from its home directory (`~/.codex`, or `CODEX_HOME`): `AGENTS.override.md` when present, otherwise `AGENTS.md`. | <https://learn.chatgpt.com/docs/agent-configuration/agents-md> | 2026-12-02 | read (doc) |
| X8 | Codex stops adding instruction files when their combined size reaches `project_doc_max_bytes`, 32 KiB by default. | <https://learn.chatgpt.com/docs/agent-configuration/agents-md> | 2026-12-02 | read (doc) |
| X9 | A custom agent is a TOML file under `~/.codex/agents/` or `.codex/agents/` that must define `name`, `description` and `developer_instructions`. The agent is identified by `name`, not by the file name. | <https://learn.chatgpt.com/docs/agent-configuration/subagents> | 2026-12-02 | read (doc) |
| X10 | Session settings in a custom agent file, `sandbox_mode` among them, do not override the parent configuration; a subagent inherits the parent turn's sandbox and approval settings. | <https://learn.chatgpt.com/docs/agent-configuration/subagents> | 2026-12-02 | read (doc) |
| X11 | An unmanaged hook has to be reviewed and trusted before it runs. Codex records trust against the hook's current hash, and a new or changed hook is skipped until it is trusted. | <https://learn.chatgpt.com/docs/hooks> | 2026-12-02 | read (doc) |
| X12 | `agents/openai.yaml` beside a skill can set `policy.allow_implicit_invocation: false`; the skill is then invoked only by name. | <https://learn.chatgpt.com/docs/build-skills> | 2026-12-02 | read (doc) |
| X13 | Command rules are `.rules` files under a `rules/` folder next to a config layer, for example `~/.codex/rules/default.rules`. Codex itself writes to that file when the user allows a command from the prompt. | <https://learn.chatgpt.com/docs/agent-configuration/rules> | 2026-12-02 | read (doc) |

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

## Not Verified

Each item names the stage that settles it. Until then, no later stage may rely on the item being true.

| ID | Open question | Why it is open | Settled by |
|---|---|---|---|
| U1 | Does Claude Code list a skill that exists only under `.agents/skills`? | The skills page does not mention the path (C4); absence from one page is not proof. | #1076, check 7 |
| U2 | Does `sandbox_mode = "read-only"` in a Codex agent file take effect under a parent session that allows writes? | The documentation says it does not (X10); the Codex port relies on it for six roles, and nothing was run. | #1076, check 5; #1081 acts on the result |
| U3 | How does Codex treat a key it does not know in an agent file: loaded, ignored or rejected? | The documentation is silent. The source struct combines `deny_unknown_fields` with a flattened config table, and the outcome was not determined by reading. | #1076, check 6 |
| U4 | Does Codex expand an import inside `AGENTS.md`, and does it read a global file outside its home directory? | Neither is stated in the documentation or the source that was read. | #1079, which builds the Codex file as a copy and so does not depend on the answer; it records what it finds |
| U5 | Does a Codex hook's trust hash cover the content of the script it runs, or only the hook definition? | The documentation says "the hook's current hash" (X11) without saying what is hashed. | #1076, check 8 |
| U6 | Does the reason a Codex hook writes to stderr reach the model? | The documentation says the hook blocks (X4); the path of the reason to the model was not found. | #1076, check 1 |
| U7 | Is an unknown `SKILL.md` frontmatter key ignored by Codex at run time? | X2 is an inference from source. | #1076, check 7 |
| U8 | Does a Codex hook that exits 2 and prints nothing let the command run on the installed version? | X5 is read from `main`, not from the installed release. | #1076, check 2 |
| U9 | Do the facts read from `main` and from the current documentation hold for the versions on the test machine? | Sources were not pinned to a release; Codex `0.173.0` changed hook failure handling (`onFailure`). | #1076, which records tool versions with each result |
| U10 | Does a file link under `~/.agents` need developer mode or elevation on Windows? | The choice to copy and not link in #1083 assumes it; no source was read for this table. | #1083 |
| U11 | How deep does Codex search inside a `.agents/skills` directory? | Not found in the documentation or the source that was read. The shared tree is one level deep (G2), which is the shallowest layout any loader could require. | #1080, which checks that Codex lists the installed shared skills |

## Decisions Taken with the Epic

- The existing repository is restructured in place; it is not replaced by a new one.
- A guard verdict of "ask" becomes a block with a reason on a tool whose hooks cannot ask. X6 is the reason for Codex; #1078 confirms the decision in review.
- A Gemini CLI or Antigravity adapter is out of scope. The layout leaves room for one; it is built when a tool is chosen.
- Rewriting the skills that direct Claude Code features is out of scope. #1084 decides which, if any, get a follow-up issue.

## Rules for Every Stage

- Claude Code behavior does not change unless the stage says so, and the existing tests are the proof.
- Each pull request updates the documents its issue lists, adds a `CHANGELOG.md` entry, and runs `scripts/refresh-doc-index.sh`.
- A stage that settles an item under "Not Verified" moves it to the fact table with the mark **run**, the tool version and the date, or records that the design was wrong and which stage that affects.
