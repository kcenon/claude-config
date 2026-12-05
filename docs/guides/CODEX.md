# Codex CLI Guards

The installers can register the command guards of `core/guards/` for [Codex CLI](https://learn.chatgpt.com/docs/hooks) as well as for Claude Code, with a `config.toml` template and command rules beside them ([#1078](https://github.com/kcenon/common_harness/issues/1078), stage 4 of the [tool-neutral layout](../design/tool-neutral-layout.md)). Since [#1083](https://github.com/kcenon/common_harness/issues/1083) the target is one of the tools an install chooses (`--tools`); without a choice it is on when Codex CLI is found on the machine, and a Claude Code install does not change when it is off.

## What Is Installed

Everything goes under `$CODEX_HOME`, which is `~/.codex` unless set. Nothing under `~/.claude` or `.claude` is read or written.

| Path | From | What it is |
|---|---|---|
| `hooks/pre-tool-use.sh` (POSIX) | `adapters/codex/hooks/` | The Codex `PreToolUse` entry |
| `hooks/pre-tool-use.ps1` (Windows) | `adapters/codex/hooks/` | The same entry for PowerShell |
| `hooks/guards/` | `core/guards/` | The core guards: the `.sh` ones on POSIX, the `.ps1` ones on Windows |
| `hooks/lib/` (POSIX) | `core/guards/lib/` | `tokenize-shell.sh` and `timeout-wrapper.sh`, which the bash guards source |
| `hooks.json` | generated | The registration: one `PreToolUse` group with the matcher `Bash` that runs the entry, timeout 30 s |
| `agents/*.toml` | `adapters/codex/agents/` | The nine agent roles (since #1083) |
| `config.toml` | `adapters/codex/config/config.posix.toml` (POSIX), `config.windows.toml` (Windows) | The settings template, only where no `config.toml` exists; see [Config Template and Command Rules](#config-template-and-command-rules) |
| `rules/default.rules` | `adapters/codex/rules/` | The command rules |
| `.install-manifest.json` | generated | SHA-256 of each installed file, so a reinstall can tell a local edit from its own copy |

An existing `config.toml` is never overwritten. Every tool selection, this one included, also installs the shared tree in `~/.agents/` (instructions, rules, skills) under its own manifest; see [docs/install.md](../install.md#tool-selection).

### Files That Are Already There

Four of these files may exist before the install, written by the user or by Codex: `config.toml`, `rules/default.rules`, `AGENTS.md` and `hooks.json`. Each is placed by one rule, and the installer prints which case it met:

| What is in `$CODEX_HOME` | What the installer does |
|---|---|
| No such file | Writes it and records its hash in `.install-manifest.json` |
| The file an earlier install wrote, unedited (its hash is the recorded one) | Replaces it with the current version, or leaves it when it is already current |
| A file the user wrote (no recorded hash) | Keeps it byte for byte and writes the new version beside it as `<name>.claude-config` |
| A file an earlier install wrote and the user, or Codex, edited since | The same: kept, the new version beside it |

Codex itself edits two of them: the `/hooks` browser writes trust records to `config.toml`, and allowing a command from the prompt appends a rule to `rules/default.rules` (fact X13). After that a reinstall keeps the file and writes `config.toml.claude-config` or `rules/default.rules.claude-config`. Codex reads neither `.claude-config` file: copy what you want from it. `tests/scripts/test-install-codex.{sh,ps1}` pin the four cases for each of the four files.

## Turning It On

```bash
# POSIX: the shared tree and Codex only; ~/.claude is not touched
./scripts/install.sh --tools codex
./scripts/verify.sh --tools codex

# POSIX: a Claude Code install and Codex in one run
./scripts/install.sh --type 1 --tools claude,codex
./scripts/verify.sh --tools claude,codex
```

```powershell
# Windows
./scripts/install.ps1 -Tools codex          # or claude,codex
./scripts/verify.ps1 -Tools codex
```

Without `--tools` the installers take the tools found on the machine, so a machine with `codex` on `PATH` gets this target from a plain install. The #1078 names still work: `--codex-only` and `INSTALL_CODEX=only` are `--tools codex`, `--codex` and `INSTALL_CODEX=y` are `--tools claude,codex`, and `verify.ps1 -CodexOnly` and `-Codex` likewise. The POSIX entry reads the hook input with `jq`; when Codex is asked for and `jq` is missing, `install.sh` stops before writing anything, because the entry blocks every Bash call without it. A Codex that was only found is skipped with a warning instead.

## Registration

Codex reads a hook from `hooks.json` or from the `[hooks]` table of `config.toml` in the same layer (fact X4). The installer writes `hooks.json`:

- `config.toml` holds the user's own settings, and the installer does not overwrite it. A `[hooks]` table there would mean editing that file, and the template has none, so that a template written where no `config.toml` existed does not register the guards a second time.
- A separate file can be owned by the installer: its hash is in the manifest, so a reinstall knows whether the file on disk is the one it wrote.

`hooks.json` is replaced only when it is byte for byte the file the last install wrote. A `hooks.json` the user wrote, or one edited after the install, is kept, and the registration goes to `hooks.json.claude-config` beside it. To use it, copy its `PreToolUse` group into the `hooks` object of `hooks.json`, or register the same command under `[hooks.PreToolUse]` in `config.toml`. Until then `verify` reports the registration as a difference, because Codex does not read the file beside it.

## Trusting the Hook

Codex runs a hook from the user layer only after the user has trusted it (fact X11), and `codex exec` skips an untrusted hook without a message (Run Results, check 8). Installed guards protect nothing until this step:

1. Start `codex` in a terminal.
2. Open `/hooks`.
3. Trust the `PreToolUse` hook of `~/.codex/hooks.json`.

What the trust covers, read in the source of `rust-v0.172.0` (`codex-rs/hooks/src/engine/discovery.rs`, `codex-rs/tui/src/hooks_rpc.rs`) and not run, because trust is given only in the interactive browser:

- The `/hooks` browser writes `trusted_hash` under `[hooks.state."<path of hooks.json>:pre_tool_use:<group>:<handler>"]` in the user's `config.toml`.
- The hash is taken over the hook definition: the event, the matcher and the handler with its command and timeout. It does not cover the script the command runs.
- So a reinstall that changes `hooks.json` (another path, another timeout) needs the hook trusted again; until then Codex lists it as modified and does not run it. A reinstall that changes only a guard script keeps the trust, and Codex runs the new script without asking. The installer says which of the two happened.

`verify` cannot tell whether the hook is trusted now. It reads `config.toml` and reports one of two things, and never counts either as a failure:

- `TRUST: no Codex trust record ...`: no `hooks.json` `PreToolUse` hook has ever been trusted, so the guards are not running.
- `TRUST: not checked ...`: a record exists, but whether it matches the current definition would need Codex's own hash of it, which `verify` does not compute. Check `/hooks`: the hook must show as trusted, not as new or modified.

A launcher that adds `--dangerously-bypass-hook-trust` runs the hook without trust; `verify` cannot see that either.

## How a Verdict Reaches Codex

Codex blocks a tool call on exit code 2 with a reason on stderr, does not block on exit code 2 with empty stderr (fact X5), and runs the command when a hook answers with a JSON decision of `ask` (fact X6). The entry therefore answers with exit codes only:

| Core guard verdict | Entry answer |
|---|---|
| allow | exit 0, no output; a note that comes with it is dropped |
| block | exit 2, the guard's reason on stderr |
| ask | exit 2, the guard's reason; when the ask has a remedy, the line "To go on without the user, remove the concern and run the command again:" with the steps (#1094); then the line "A Codex hook cannot ask for approval, so this command was blocked. If it is intended, the user has to run it in their own terminal." |
| no guard file, unreadable input, a Bash call without `tool_input.command`, a guard that ends without a verdict, no `jq` (POSIX) | exit 2 with a reason |
| a tool call that is not `Bash` (`apply_patch`, an MCP tool) | exit 0 |

The remedies are those of [HOOKS.md: Guard ask mode](../../HOOKS.md#guard-ask-mode); the remedy line is added in every mode, since a Codex hook never asks, and `CLAUDE_GUARD_ASK_MODE` is not read on Codex. A block of several asks gets the line only when each ask has a remedy. With several verdicts a block wins over an ask. The guards run are those Claude Code registers on the same platform: `dangerous-command-guard` on every Bash call and `merge-gate-guard` when the command names `merge` (POSIX) or `gh` (Windows); on Windows also `bash-sensitive-read-guard` and `shell-env-secret-guard`. The rules and reasons are those of the core guards; see [HOOKS.md](../../HOOKS.md#core-guards). No decision log is written.

What Codex shows the model, from a run with `codex-cli 0.172.0` on 2026-12-02: `Command blocked by PreToolUse hook: <reason>. Command: <command>`.

## Checked With Codex

The entry was registered as a session-flag hook (`-c hooks.PreToolUse=[...]` with `--dangerously-bypass-hook-trust`, as `tests/cross-tool/run-codex.sh` does) and `codex exec` was asked to run one command in a temporary git project. `codex-cli 0.172.0`, macOS, 2026-12-02:

| Command | Verdict | Result |
|---|---|---|
| `touch <project>/marker` | allow | Ran; the marker was created |
| `touch <project>/marker; git push origin main` | block | Did not run; the model received `Command blocked by PreToolUse hook: Direct push to protected branch 'main' is blocked by branching policy. ...` |
| `touch <project>/marker; git stash clear` | ask | Did not run; the tool error held the guard's reason and the line about the user's own run |

The installed `hooks.json`, the trust step and Windows were not run against Codex. CI runs the entry, the installers and `verify` without Codex: `tests/hooks/test-codex-hook.{sh,ps1}` and `tests/scripts/test-install-codex.{sh,ps1}`.

## Agent Roles

The nine agent roles are generated for Codex from the same role files as for Claude Code (#1081): `python3 tools/gen_agents.py` writes `adapters/codex/agents/<name>.toml` from `core/agents/<name>.md`. Since #1083 the Codex target copies them to `~/.codex/agents/`, tracked by the Codex manifest; a file edited there is kept on reinstall and reported by `verify`.

| Role | `writes` | Enforced on Codex |
|---|---|---|
| `analyst` | true | Not needed |
| `documentation-writer` | true | Not needed |
| `refactor-assistant` | true | Not needed |
| `code-reviewer` | false | No |
| `codebase-analyzer` | false | No |
| `dependency-auditor` | false | No |
| `qa-reviewer` | false | No |
| `structure-explorer` | false | No |
| `test-strategist` | false | No |

What a generated file holds, and why:

- Only `name`, `description` and `developer_instructions`, the three keys Codex requires (fact X9). Codex drops the whole role when its file has a key it does not know (Run Results, check 6), so the generator writes no other key. The Claude Code settings of a role (`model`, `tools`, `maxTurns`, `memory` and the rest) have no Codex counterpart in the file.
- No `sandbox_mode`. An agent file cannot override the sandbox of the session that starts the agent (fact X10), and an agent with `sandbox_mode = "read-only"` wrote a file in a `workspace-write` session (Run Results, check 5). Writing the key would suggest a limit that does not exist.
- So the six read-only roles are not read-only on Codex. The first line of their `developer_instructions` says so and tells the agent not to create, change or delete files; that is an instruction to the model, not a limit Codex enforces. A session that must not write has to run with a read-only sandbox itself.

Checked with `codex-cli 0.172.0` on macOS, 2026-12-03: the nine files were declared with `-c agents.<name>.config_file=<file>` in `codex exec`, Codex printed no warning about a malformed role, and the model listed all nine as agent types it could spawn. No role was spawned, and discovery from `~/.codex/agents/` was not run. The roles of the hand-made port were not compared, because the port is not on the machine where this was done.

## Config Template and Command Rules

The hand-made Codex port that this target replaces was never available where this was built, so the template and the rules were written new, not copied. Each key and rule was checked against the Codex documentation and `codex-cli 0.172.0` (facts X15 and X16 of the [design](../design/tool-neutral-layout.md#codex-cli)).

### config.toml

`adapters/codex/config/config.posix.toml` (installed by `install.sh`) and `config.windows.toml` (installed by `install.ps1`). The installer writes the template as `config.toml` only where none exists: a machine without Codex settings gets a working start, and a `config.toml` that is there is the user's and is kept, with the template beside it as `config.toml.claude-config` (see [Files That Are Already There](#files-that-are-already-there)).

| Key | Value | Why | Checked with |
|---|---|---|---|
| `approval_policy` | `"on-request"` | Codex asks before a command leaves the sandbox | Config reference (`on-request`, `never`, granular; `untrusted` unsupported, `on-failure` deprecated); `codex --help` lists `on-request` and `never` |
| `sandbox_mode` | `"workspace-write"` | Commands write in the workspace only; the documented lower-risk preset with `on-request` | Config reference; `codex --help` (`-s`) lists the three values |
| `sandbox_workspace_write.network_access` | `false` | No outbound network from sandboxed commands | Config reference (boolean) |
| `features.hooks` | `true` | The guards run only while hooks are on; on by default, set so the file says so | Config reference and config basics (on by default, stable); `codex doctor` lists `hooks` among the enabled features |
| `windows.sandbox` (Windows only) | `"elevated"` | The native Windows sandbox. The documentation prefers `mxc` where the device and policy support it, and an explicit `mxc` fails where MXC is unavailable; `elevated` needs a one-time setup with administrator rights. `unelevated` only when elevated setup is unavailable and policy permits | Config reference (`mxc`, `elevated`, `unelevated`) and config basics |

How the keys were checked: each template was put as `config.toml` in a temporary `CODEX_HOME` (with a temporary `HOME`) and loaded with `codex --strict-config doctor --json` (`codex-cli 0.172.0`, macOS, 2026-12-04). The `config.load` check reported `config.toml parse = ok`, no startup warning (an unknown key gives one: `bogus_key_x` was reported as ignored), approval policy `OnRequest`, and `hooks` enabled. A copy with `sandbox_mode = "bogus"`, and one with `windows.sandbox = "bogus"`, failed to load, so the values are validated, not ignored. Not checked: that `workspace-write` and `network_access = false` hold in a real session (doctor shows the file and network sandbox only as "restricted"), and anything on Windows. `codex doctor` also probes the network, so CI does not run it; `tests/scripts/test_codex_config.py` checks the templates without Codex: valid TOML (`tomllib`, Python 3.11+; `tomli` on older Pythons, and with neither the case fails and names what to install), every key in its table of checked keys with an allowed value, no `[hooks]` table, nothing that turns the sandbox or approvals off, and the Windows template equal to the POSIX one plus `[windows]`.

### rules/default.rules

Codex command rules (fact X13, X15) add to the guards; they do not replace them. A rule is matched against the command's words as a prefix, before the command runs, and Codex itself applies it, with no hook and no trust step (from the documentation; no Codex session was run with the installed file). But it sees only a word prefix: it cannot tell a protected branch from another, follow a pipe into a shell, or ask. So the file holds only blocks that a word prefix states exactly and that the core guards make too:

| Rule | Decision | Core guard |
|---|---|---|
| `rm` with `-r`, `-R`, `-rf`, `-fr`, `-Rf`, `-fR` or `--recursive`, then `/` | `forbidden` | `dangerous-command-guard`: block |
| `gh repo delete` | `forbidden` | `dangerous-command-guard`: block |

Left to the guards, because a prefix rule would forbid more or less than they do:

| Guard rule | Why not a command rule |
|---|---|
| Push to `main`, `master` or `develop` | The guard allows `git push origin main --dry-run`; the prefix `git push origin main` would forbid it. A refspec such as `feat:main` is one word the prefix cannot see into. |
| `git push --force` | The guard allows `--dry-run` with it and prefers `--force-with-lease`; the flag can stand anywhere after `push`. |
| `curl ... \| sh` and other pipes into an interpreter | Codex checks each part of a pipe on its own (X15); `curl` and `sh` alone are fine. |
| Recursive deletes of other top-level directories, `chmod 777` of system files, `eval` and `bash -c` with a payload | The guard decides from the argument's value or from a tokenized script; a prefix sees neither. |
| The commands the guards ask about (`git stash clear`, `git clean -f`, `git reset --hard` in a dirty tree) | A `prompt` rule would ask, but the Codex entry already blocks these with the user's-own-run note; an ask that the hook then blocks adds nothing. |

Every rule decides `forbidden`; an `allow` rule would run a command outside the sandbox without asking, so the file has none. The file is placed like `config.toml`: written where there is none, kept when it is the user's or when Codex has appended an allowed command, with the shipped rules then beside it as `default.rules.claude-config`.

How the rules were checked: with `codex execpolicy check --rules adapters/codex/rules/default.rules -- <command>` (`codex-cli 0.172.0`, temporary `CODEX_HOME` and `HOME`), which loads the file, verifies its `match` and `not_match` examples, and prints the decision. `tests/scripts/test-codex-rules.{sh,ps1}` run every example that way where `codex` is installed (`CODEX_BIN` names another one) and print `codex not found: not run` where it is not, as in CI; those cases are then not counted. Without Codex they still check that every command a rule forbids is blocked by the core guards through the Codex entry, POSIX and Windows, and `test_codex_config.py` checks the grammar and the examples with its own prefix matcher.

`verify` counts `rules/default.rules` as in sync when every `prefix_rule` block of the repository's file is in it, so the rules Codex appends do not make it a difference. A `config.toml` that is not the template is reported (`INFO`) and never counted: it is the user's, or Codex has written trust records to it. Only a missing `config.toml` is a `MISS`.

## Comparing a Hand-Made Port

The comparison of the port's six guards with the core guards, which #1078 asks for, was **not run**: no port was available. It is one command once a port is on the machine:

```bash
tools/compare-codex-port.sh /path/to/codex-port
# or: CODEX_PORT_DIR=/path/to/codex-port tools/compare-codex-port.sh
```

The tool assumes nothing about the port's layout or test format. It runs every `*guard*.sh` of the port outside its `tests/` as a black box in the Codex hook contract (JSON on stdin; exit 2 with a reason, or a JSON `deny`, blocks), and puts the same commands to the core guards through `adapters/codex/hooks/pre-tool-use.sh`. The commands are those of this repository's guard tests: the fixtures of `tests/hooks/fixtures/dcg-corpus/`, the cases of `tests/hooks/test-dangerous-command-guard.sh` and the examples of `rules/default.rules` (`--list-corpus` prints them; `--corpus <file>` adds more, one per line, such as the cases of the port's own tests copied by hand). It prints a Markdown table of every command the two sides judge differently. A command the port blocks and the core allows is a rule the port has and the core lacks; each row needs a decision in the pull request that uses the table: add the rule to `core/guards/`, or drop it with a reason.

| Exit | Meaning |
|---|---|
| 0 | No difference, or no port given (`port directory not given: comparison not run`) |
| 1 | Differences; the table follows |
| 2 | A usage error, or a port directory that does not exist |
| 3 | No guard script in the port, or `protocol mismatch: comparison not possible`: a port guard exited with another code, or with 2 and no reason, so its verdicts cannot be read as Codex reads them |

What it does not cover: the port's `.ps1` guards (counted, not run), commands that name `merge` (left out, because `merge-gate-guard` asks GitHub about them), and the port's `sonar-fix` fixtures and agent roles. Every guard runs with `HOME`, `CODEX_HOME` and `CLAUDE_LOG_DIR` in a temporary directory. `tests/scripts/test-compare-codex-port.sh` proves the tool on a fake port of two guards, one blocking more than the core and one less, and on guards outside the contract.

The port's own tests were not carried over. Their counterparts here are `test_codex_config.py` for `tests/config/validate_toml.py`, `test-codex-rules.{sh,ps1}`, and the guard suites under `tests/hooks/` for `tests/hooks/test-guards.*`.

## Not Part of #1078

Not part of #1078 at all: the global instructions in `~/.codex/AGENTS.md` (#1079), the shared skills (#1080), and the agent definitions (#1081, see [Agent Roles](#agent-roles)). The six roles the port marks read-only are not read-only on Codex: `sandbox_mode` in an agent file does not override the parent session (Run Results, check 5).

## Global Instructions (AGENTS.md)

Since #1079 the Codex target also writes `$CODEX_HOME/AGENTS.md`, the global instructions Codex reads in every session (fact X7). It is built, not linked or imported:

1. The source is `core/instructions/global.md.tmpl`, the same text `~/.claude/CLAUDE.md` imports from `~/.agents/instructions.md`.
2. The installer renders it for the content-language policy: the one chosen in the same run with `--tools claude,codex`; with `--tools codex`, which asks no language question, `CONTENT_LANGUAGE` from the environment, else the policy an earlier Claude Code install recorded in `~/.claude/settings.json`, else English. The same policy renders `~/.agents/instructions.md`, so a Codex run does not re-render the file Claude Code imports. The developer comment of the template is dropped.
3. The result is placed like `hooks.json`: written when there is no `AGENTS.md`, replaced when it is byte for byte the file the last install wrote, and otherwise kept, with the new text written to `AGENTS.md.claude-config` beside it. Copy what you want from that file into `AGENTS.md`; Codex reads only `AGENTS.md` (or `AGENTS.override.md`).

A copy, because Codex reads no global file outside its home directory and no documentation or source read for the design says it expands an `@` import (U4); a copy is right either way.

Codex stops adding instruction files once their combined size reaches `project_doc_max_bytes`, 32 KiB by default (X8). The global text is about 2.5 KB and the project `AGENTS.md` about 11.4 KB with the routing table of #1082; `tests/scripts/test-shared-instructions.sh` fails when either, or both together, reach 32 KiB under any content-language policy, and the installer warns when the rendered file does.

`verify --tools codex` counts `AGENTS.md` as in sync when it is the shared text rendered for one of the four policies; they do not read `~/.claude`, where the chosen policy is recorded. An `AGENTS.md` that differs is a difference, and the message names `AGENTS.md.claude-config` when the shared text is only there. To remove it, delete `AGENTS.md` if the installer wrote it (its hash is in `.install-manifest.json`) and `AGENTS.md.claude-config` if present.

A project's `AGENTS.md` is written by the project install of the Claude Code installers and `scripts/init-project.*`, not by this target; see [INSTALLATION.md](INSTALLATION.md#files-a-project-gets). The project `.codex/` layer is not written.

## Rules Read on Demand

Codex has no counterpart of the Claude Code feature that loads a rule when a file matching its `paths:` is touched. Since #1082 the project `AGENTS.md` names the rules instead: the section Rules Read on Demand has one row per rule, with the file (`rules/<area>/<name>.md`) and the patterns of the files it applies to, and the section Reference Documents lists the longer examples and templates under `rules/reference/`. The paths are relative to `.agents/` in the project, or to `~/.agents/` when the project has none.

The model reads such a file when it sees that the work matches; nothing makes it do so, which is the cost of a form every tool can follow. The rule text is the same file Claude Code loads from `.claude/rules/`, and the table is built from the same `paths:`, so the two cannot disagree.

The files come from `core/rules/`. The project install of the Claude Code installers and `scripts/init-project.*` copy them to `.agents/rules/` beside the project `AGENTS.md`, and the global install copies them to `~/.agents/rules/` beside `~/.agents/instructions.md`. Since #1083 every tool selection installs `~/.agents/rules/`, `--tools codex` too; the project copies still come with a project install. Whether Codex follows the table was not run; see [Stage 8 Results](../design/tool-neutral-layout.md#stage-8-results).

## Skills

Codex reads skills from `~/.agents/skills/` and from `.agents/skills/` in the project (fact X1). Since #1080 the skills whose text depends on no Claude Code feature are written once, in `core/skills/`, and installed there:

| Scope | Skills | Installed to |
|---|---|---|
| Global | `branch-cleanup`, `ci-fix`, `doc-index`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `issue-work`, `pr-work`, `preflight`, `release`, `research`, `risk-control`, `sonar-fix`, `soup-inventory`, `traceability` | `~/.agents/skills/`, beside `~/.agents/instructions.md`, by every tool selection |
| Project | `api-design`, `ci-debugging`, `code-quality`, `coding-guidelines`, `doc-update`, `documentation`, `git-status`, `performance-review`, `pr-review`, `project-workflow`, `security-audit` | `.agents/skills/`, by the project install and by `scripts/init-project.*` with the full profile |

Codex does not get `fleet-orchestrator`, `harness` or `memory-review`: they name Claude Code features and stay in `adapters/claude/skills/`. Of `issue-work`, `pr-work` and `release` Codex gets the shared workflow; their Claude Code parts (team mode, for `issue-work` and `pr-work` also `--auto-restart`, and for `pr-work` the note on `gh` and the Claude Code sandbox, see below) are in `adapters/claude/skills/issue-work/`, `adapters/claude/skills/pr-work/` and `adapters/claude/skills/release/`, and only the Claude Code copy has them. #1084 decided which of them become available on Codex; see [Workflows Not Available on Codex](#workflows-not-available-on-codex). A shared skill that names one of them, such as `research` naming `harness`, still works on Codex; only the hand-off to that skill does not exist there.

Claude Code runs every global skill only when the user names it (`disable-model-invocation: true`). For those skills, and for `doc-update` and `git-status`, `tools/gen_skills.py` writes `agents/openai.yaml` beside the `SKILL.md` with `policy.allow_implicit_invocation: false`: Codex then does not start the skill by itself, and `$<skill name>` still runs it. The key is read from the Codex skills documentation (fact X12); no Codex session was run against the installed files.

`research`, `issue-work`, `pr-work` and `release` name the shared invariants by `_shared/invariants.md` in the skills directory. That file is installed for Claude Code only, so on Codex the reminder they describe has nothing to read. #1083 did not install it to `~/.agents/`: it names `~/.claude` paths, which the shared tree must not.

Since #1083 the skills are written by `--tools codex` too.

### Workflows Not Available on Codex

#1084 recorded, for each of the seven Claude-bound skills, the Claude Code features it uses and whether Codex has them; the feature table and the reasons are in [Claude-Bound Skills](../design/tool-neutral-layout.md#claude-bound-skills). The decision is a recommendation the owner can overturn. `soup-inventory` moved to the shared tree in #1100, the solo and batch workflows of `issue-work` in #1101 and of `pr-work` in #1102, and the solo flow of `release` in #1103. That ends the four follow-up issues of #1084; the remaining three skills stay Claude-only and do not run on Codex.

| Workflow | Skill | On Codex | Why |
|---|---|---|---|
| SOUP register | `soup-inventory` | Yes, since #1100 | Shared skill; see [Skills](#skills). Not run in a Codex session. |
| Issue to pull request | `issue-work` | Solo and batch since #1101; team mode and `--auto-restart` not | Shared skill; see [Skills](#skills). Team mode uses Claude Code Agent Teams and messages to running agents, and `--auto-restart` uses the Claude Code session-resume file; neither is verified on Codex, so both are in the Claude Code part. Without it, `--team` runs solo mode and `--auto-restart` is ignored with a notice (the interactive gate runs). Not run in a Codex session. |
| Fix a failing pull request | `pr-work` | Solo and batch since #1102; team mode and `--auto-restart` not | As `issue-work`. The note on how `gh` runs outside the Claude Code sandbox (`sandbox.excludedCommands`) is not verified on Codex and is in the Claude Code part too; without it, the skill follows the `gh` invariant of the tool's instruction file. Not run in a Codex session. |
| Release | `release` | Solo since #1103; team mode not | Shared skill; see [Skills](#skills). Team mode uses Claude Code Agent Teams and messages to running agents, which are not verified on Codex, so it is in the Claude Code part. Without it, `--team` runs solo mode with a notice. Not run in a Codex session. |
| Directive across many repositories | `fleet-orchestrator` | No | It polls background subagents without blocking; nothing in this repository shows Codex can. Run the per-repository workflow (`issue-work`) in each repository instead. |
| Agent team design | `harness` | No | It writes Claude Code agent files, agent memory and Agent Teams orchestrators. A Codex agent file holds three keys and loses the role on any other (Run Results, check 6). |
| Memory review | `memory-review` | No | It reviews Claude Code's auto-memory in `~/.claude/memory-shared/` ([MEMORY_SYNC.md](../MEMORY_SYNC.md)). |

A batch of `issue-work` or `pr-work` on Codex delegates each item to a subagent. One Codex subagent was seen to run (Run Results, check 5); the batch delegation of these skills was not run on Codex. `--inline` processes the items without a subagent.

## Coverage on Codex

See [THREAT_MODEL.md](../THREAT_MODEL.md) for what the guards cover on Codex. In short: the guards see only Bash calls; on POSIX there is no counterpart of the Claude Code sandbox read-deny, so a read of a secret file through Bash is not stopped; and nothing is guarded before the trust step.

## Removing It

`./scripts/install.sh --uninstall codex` (Windows: `./scripts/install.ps1 -Uninstall codex`) deletes each file listed in `~/.codex/.install-manifest.json` whose bytes are still the installed ones, then the manifest. A file edited since the install is kept and named: `config.toml` once Codex has written a trust record to it, `rules/default.rules` once it holds an allowed command. A template `config.toml` nobody changed is removed. A `config.toml`, `rules/default.rules`, `hooks.json` or `AGENTS.md` the installer did not write, `~/.agents/` and `~/.claude/` stay; when a kept `hooks.json` still registers the entry, the run says so, and the `PreToolUse` group has to be removed from it by hand.

`./scripts/clean-install.sh` (Windows: `./scripts/clean-install.ps1`) removes those kept files too, after copying them to `~/.agents/backups/clean-install-<timestamp>/codex/`, and installs again: `config.toml`, `hooks.json`, `AGENTS.md` and `rules/default.rules` are the installer's again, and the `.claude-config` files beside them are gone. The trust records in the old `config.toml` go with it, so trust the `PreToolUse` hook in `/hooks` again. `auth.json`, sessions, history and logs stay. A tool counts as installed only when this repository's install manifest is there: a Codex CLI setup this repository never installed is left alone unless `codex` is selected. A `--tools` list that leaves out an installed tool removes what this repository installed for it without installing it again, and a `config.toml` or other file of yours that the manifest does not track stays. See [Clean Install](../install.md#clean-install).
