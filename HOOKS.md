# Hook Configuration Guide

This document describes the Hook settings included in common_harness.

> **Authoritative inventory**: the [Auto-Generated Hook Catalog](#auto-generated-hook-catalog) at the bottom of this document is the single source of truth for the list of hooks shipped under `adapters/claude/hooks/`. It is regenerated from the leading comment block of each hook script by `scripts/gen-hooks-md.sh` and verified in CI by `.github/workflows/validate-hooks-doc.yml`. The narrative sections that follow provide additional context for the most-used hooks but defer to that catalog for the canonical list.

## Overview

Hooks are user-defined commands that automatically execute during specific Claude Code events.

## Hook Policy

Since #964 common_harness registers hooks only for destructive, irreversible operations and for a few functional contracts. Style, workflow and policy rules are not hooks: they are instructions in `global/CLAUDE.md` and the shared `core/instructions/global.md.tmpl` it imports, or native controls: the tool contracts, `permissions.deny`, the Bash sandbox, the git hooks and the server-side workflows.

The rules for a review loop between an orchestrator, a worker and a reviewer are of that kind. The [verification contract](global/skills/_internal/harness/reference/verification-contract.md) is guidance, enforced by the templates of the `harness` skill: no hook reads its evidence ledger, counts its rounds or blocks a tool call because of it (#1057).

A guard decides by this rule:

1. **Deny** an operation when it is irreversible **and** it reaches beyond the working tree or affects shared state.
2. **Ask** (`permissionDecision: "ask"`) when it is irreversible but scoped to the working tree, or when it rewrites or deletes a shared ref.
3. **Allow** everything recoverable through the reflog, the remote or VCS history.

### Registered hooks

`global/settings.json` registers 6 hook entries:

| Event / matcher | Hook | Role |
|-----------------|------|------|
| PreToolUse `Bash` | `dangerous-command-guard` | Deny and ask tiers for destructive shell, `git` and `gh` operations |
| PreToolUse `Bash` | `merge-gate-guard` | Deny `gh pr merge` while any check is not green |
| PreToolUse `Edit\|Write` | `memory-write-guard` | Validate writes to the shared memory repository; allow everything else |
| SessionStart | `memory-integrity-check` | Memory-sync health summary; silent without memory sync |
| PostToolUse `Read` | `memory-access-logger` | Log reads of shared-memory files (path only) |
| SessionEnd | `prune-permission-rules` | Prune `permissions.allow` entries that can never match again |

The installers register the three memory hooks only where memory sync is set up: `~/.claude/memory-shared` exists, or `CLAUDE_MEMORY_REPO_URL` is set for the install run (#1024). Without memory sync, `~/.claude/settings.json` holds the other three, so a Bash call starts one hook process, two when it contains `gh pr merge`, and an Edit, Write or Read starts none. `global/settings.windows.json` registers the same events, and its `Edit|Write` dispatcher goes with the memory hooks, because `memory-write-guard` is the only guard it routes. On Windows the `Bash` matcher goes through the [Bash dispatcher](#bash-guard-dispatcher-windows), which also runs the Windows-only `bash-sensitive-read-guard` and `shell-env-secret-guard`, because Windows has no OS sandbox. Its first stage answers, in the hook's own bash process, the calls no guard rule can match, and starts `pwsh` only for the rest (#1041).

### Where the removed rules live now

Issue #964 removed 32 registrations and #1023 four more. A reinstall prunes their script files from `~/.claude/hooks/` and keeps any you edited locally.

| Removed hook(s) | Replaced by |
|-----------------|-------------|
| `pre-edit-read-guard` (PreToolUse and PostToolUse) | The native Edit/Write contract; the `global/CLAUDE.md` invariant stays |
| `sensitive-file-guard` | `permissions.deny` `Read(...)` rules, which also block Edit and Write on the path (Claude Code 2.1.228+) |
| `bash-write-guard` | The Bash sandbox write allowlist (macOS, Linux); `global/CLAUDE.md` |
| `bash-sensitive-read-guard`, `shell-env-secret-guard` (`.sh`) | The Bash sandbox read-deny covers secret files under the working directory on macOS and Linux, plus the home credential files [listed in ENFORCEMENT.md](ENFORCEMENT.md#secrets-outside-the-working-directory), which also names the ones left readable on purpose. Nothing there replaces the check on printing a secret-bearing environment variable. The `.ps1` guards stay on Windows |
| `gh-write-verb-guard`, `github-api-preflight` | The destructive `gh` arms of `dangerous-command-guard`; no `additionalContext` injection |
| `commit-message-guard`, `attribution-guard` | The `commit-msg` git hook; `settings.json` `attribution: ""` |
| `pr-language-guard`, `traceability-guard` | The shared instruction in `~/.agents/instructions.md`; the `pre-push` git hook and the skills check traceability |
| `conflict-guard` | git refuses most operations during a merge or rebase |
| `pr-target-guard`, `push-target-guard` | `validate-pr-target.yml` (server-side); the protected-branch push arm moved into `dangerous-command-guard` |
| `team-limit-guard` | Nothing; creating a team is not destructive |
| `markdown-anchor-validator` (project layer) | Nothing |
| `session-logger`, `subagent-logger`, `tool-failure-logger`, `task-completed-logger`, `config-change-logger`, `cwd-change-logger`, `pre-compact-snapshot`, `post-compact-restore`, `instructions-loaded-reinforcer`, `post-task-checkpoint`, `prompt-validator`, `task-created-validator`, `version-check` | Nothing; Claude Code's own transcripts and debug logs cover diagnostics |
| `worktree-create`, `worktree-remove` (#1023) | Claude Code's own `git worktree` logic. A `WorktreeCreate` hook replaces it even inside a git repository, and this one handed back an empty directory. Outside git, `--worktree` now fails instead |
| `permission-denial-logger` (#1023) | Nothing; `PermissionDenied` fires only in auto mode, which both profiles disable |
| `cleanup` (#1023) | Nothing; no hook creates the `claude_*` files it deleted, and the OS cleans `TMPDIR` |

### Shared libraries and their consumers

The installers deploy these libraries to `~/.claude/hooks/lib/`; the two that the core guards source keep that installed place, and an installed core guard reads `~/.claude/hooks/lib/` when no `lib/` sits beside it (#1077). Each one has a consumer. Remove a library once it loses its last consumer: the install manifest then prunes the installed copy on the next reinstall (#975).

| Library | Source | Consumer |
|---------|--------|----------|
| `tokenize-shell.sh` | `core/guards/lib/` | Sourced by the core `dangerous-command-guard.sh`; `dangerous-command-guard.ps1` carries a PowerShell port of its splitter |
| `timeout-wrapper.sh` | `core/guards/lib/` | Sourced by the core `merge-gate-guard.sh` |
| `CommonHelpers.psm1` | `adapters/claude/hooks/lib/` | Imported by every `.ps1` hook except `memory-integrity-check.ps1`, and by `global/scripts/weekly-usage.ps1` |
| `validate-commit-message.sh` | `hooks/lib/` | No hook sources the deployed copy. `~/.agents/instructions.md` points readers at it for the exact attribution rules; the `commit-msg` git hook sources the copy that `hooks/install-hooks.sh` installs into `.git/hooks/lib/` |
| `validate-language.sh` | `hooks/lib/` | `~/.agents/instructions.md` names it as the source of the `CLAUDE_CONTENT_LANGUAGE` rules |
| `validate-traceability.sh` | `hooks/lib/` | The `pr-work` skill: `reference/traceability-impact-template.md` resolves `../../../../hooks/lib/validate-traceability.sh`, which is this copy once installed. The `pre-push` git hook uses its own copy in `.git/hooks/lib/` |

`hooks/lib/installer-fetch.sh` and `hooks/lib/InstallerFetch.psm1` are used by the installers from the repository checkout and are not deployed.

## Quick Navigation

| I want to... | See |
|--------------|-----|
| Know which hooks run and why | [Hook Policy](#hook-policy) |
| Protect sensitive files from being read | [Sensitive File Protection](#1-sensitive-file-protection-permissionsdeny) |
| Deny or confirm destructive commands | [Destructive Command Guard](#2-destructive-command-guard-pretooluse) |
| Let the model resolve a confirmation instead of asking me | [Guard ask mode](#guard-ask-mode) |
| Block gh pr merge when any check is non-passing | [Merge Gate Guard](#3-merge-gate-guard-pretooluse) |
| Guard and observe the shared memory repository | [Memory Hooks](#4-memory-hooks) |
| Prune dead permission rules | [Session-End Housekeeping](#5-session-end-housekeeping-sessionend) |
| Auto-format code after edits | [Auto Formatting](#1-auto-formatting-posttooluse) |
| Block direct pushes to protected branches | [Pre-push Protected Branch Guard](#git-hooks-pre-push-protected-branch-guard) |
| Understand how Bash guards are dispatched on Windows | [Bash Guard Dispatcher](#bash-guard-dispatcher-windows) |
| Understand how Edit/Write guards are dispatched on Windows | [Edit Guard Dispatcher](#edit-guard-dispatcher-windows) |
| Add my own custom hook | [Adding New Hooks](#adding-new-hooks) |
| Set up hooks on Windows | [Windows Support](#windows-support-powershell) |

## Configuration File Locations

| File | Purpose | Scope |
|------|---------|-------|
| `global/settings.json` | Global Hook settings | All projects |
| `project/.claude/settings.json` | Project Hook settings | Current project only |

## Global Hooks (global/settings.json)

> **Registration differs by platform for the `Bash` and `Edit|Write`
> matchers.** On POSIX, `global/settings.json` registers each guard as its own
> hook, so the per-guard `Timeout:` values in the sections below are the values
> in force. On Windows, `global/settings.windows.json` registers exactly one hook
> on each of those matchers — the [Bash dispatcher](#bash-guard-dispatcher-windows)
> and [`edit-guard-dispatcher.ps1`](#edit-guard-dispatcher-windows) — which front
> their guards: the guards share the dispatcher's 25 s internal budget rather
> than carrying their own. Sections 2 and 3 describe the Bash-matcher guards;
> `memory-write-guard` (section 4) is the `Edit|Write` one.

### 1. Sensitive File Protection (permissions.deny)

*Prevents accidental exposure of secrets — Claude will never read your .env or credentials, even if asked directly.*

**Mechanism**: no hook since #964. `permissions.deny` in `global/settings.json` and `global/settings.windows.json` lists a `Read(...)` rule for each pattern below, and a `Read` deny also blocks Edit and Write on the same path (Claude Code 2.1.228+). See [Permission Settings](#permission-settings).

**Denied targets**:
- Filename patterns: `.env` (incl. `.envrc`, `.env.*`, and the `*.env` suffix form such as `production.env`), `.pem`, `.key`, `.p12`, `.pfx`, `*password*`, and SSH key basenames `id_rsa`, `id_ed25519`, `id_ecdsa`, `id_dsa` (incl. suffixed variants)
- Path patterns: `secrets/`, `credentials/`, `passwords/`, plus `credentials` and `config` under `.aws/`. The plugin-only fallback shares the filename set but additionally blocks `private/`; it stands down when the full suite is active (see [Plugin vs Global](docs/plugin-vs-global.md#retained-divergences)).
- Home-anchored: the credential files listed in [Secrets outside the working directory](ENFORCEMENT.md#secrets-outside-the-working-directory) (#973, #982). The patterns above start with `**/` and are relative to the working directory, so they match only under it.

**Shell channel**: on macOS and Linux the Bash sandbox read-deny covers `cat .env` and similar reads of files under the working directory, plus the home-anchored files. Such a rule also stops a sandboxed tool that reads the file for its own config, so some files stay readable on purpose; see [Secrets outside the working directory](ENFORCEMENT.md#secrets-outside-the-working-directory). Windows has no OS sandbox, so `bash-sensitive-read-guard.ps1` runs in the [Bash dispatcher](#bash-guard-dispatcher-windows) there.

### 2. Destructive Command Guard (PreToolUse)

*Stops irreversible mistakes before they happen, and asks before destructive ones.*

**Files**: `adapters/claude/hooks/dangerous-command-guard.sh`, `adapters/claude/hooks/dangerous-command-guard.ps1` (Claude Code entries: payload, JSON answer, decision log); the rules are in `core/guards/dangerous-command-guard.sh`, `core/guards/dangerous-command-guard.ps1` (see [Core guards](#core-guards)). The file name predates #964 and is kept: installed plugins read it as a probe key, and the decision log and the Windows dispatcher entry use it.

**Deny** (irreversible and reaching beyond the working tree or shared state):
- recursive `rm` of `/`, a top-level directory, a home directory, `~` or `$HOME`, or of a path that reaches one of them through `..` or a symbolic link; see [Absolute paths](#absolute-paths)
- a download piped to an interpreter (`curl ... | sh`, `curl ... | sudo bash`, `curl ... | $SHELL`)
- `chmod 777` and setuid changes; IFS obfuscation
- a direct `git push` to `main`, `master` or `develop`, including a refspec-less push whose upstream is one of them
- `gh repo delete`, and `gh api -X DELETE repos/<owner>/<repo>`

**Ask** (irreversible but local, or rewriting or deleting a shared ref):
- `git reset --hard`, `git checkout -- <path>` / `.` / `-f`, `git switch -f` / `--force` / `--discard-changes`, and `git restore` without `--staged`, only when the work tree has changes
- `git clean -f`, `git stash drop` / `clear`
- `git push --force` / `-f` / `+<ref>` (not `--force-with-lease`), `git push --delete` / `-d`, `git push <remote> :<ref>`
- recursive `rm` of `.`, `..`, `*`, `.*`, `.git`, a path outside the repository, or an absolute path outside the session temp roots; `find ... -delete`; any `rm` through `find -exec`, `xargs` or `parallel`
- `gh <group> delete` / `delete-asset` and every other `gh api -X DELETE`

**Allow**: everything else, for example `rm -rf build`, a recursive `rm` below a session temp root, `git reset --soft`, `git push --force-with-lease` to a work branch and `git branch -D`.

**The real command**: the checks read the command itself, not the first word of a sub-command. Every word goes through shell quote removal, so `r"m"`, `r\m` and `'rm'` are all `rm`, and `~"/x"` is `~/x`. A backslash-newline joins its lines. The `&` and `|` of a redirection are not separators (#1033): `2>&1`, `>&2`, `<&0`, `&>file`, `&>>file` and `>|file` stay words of their command, so `curl ... 2>&1 | bash` is a fetch piped to a shell. A lone `&`, `&&`, `|&` and the `&` of an escaped `\>&` still end a command. A backslash makes the next character plain, so `echo \;` is one command and the `\'` of `echo \' ; rm -rf ~` opens no quote: that command is denied. Shell grammar is dropped first: `if`, `then`, `elif`, `else`, `while`, `until`, `do`, `!`, `{`, `(`, `coproc`, a case pattern, a function head and the `)` that closes a subshell, so `for x in a; do rm -rf ~; done` and `(cd repo && git push origin main)` are denied. A one-word subshell keeps its word as the command (#1034): only a closing `)` and redirections may follow a subshell, while a case pattern is followed by its command, so `curl ... | (bash)` and `(bash) 2>&1` are read as bash, and the `(a)` of `case $x in (a) ls;; esac` is dropped. A pattern on a line of its own reads as a command without arguments, as a pattern without its opening parenthesis already did. `for` and `select` keep their words as data, so `for x in rm -rf ~; do :; done` is allowed. A `cd` inside a subshell ends with it. Then go leading `NAME=value` words and redirections, also one whose target is the next word (`>& f rm -rf ~`, `<< EOF rm -rf ~`), and these wrappers with their own flags, in any number and order: `sudo`, `doas`, `env`, `command`, `builtin`, `nice`, `ionice`, `nohup`, `time`, `stdbuf`, `exec`, `timeout`, `gtimeout`, `caffeinate`, `chronic`, `unbuffer`, `setsid`, `xargs`, `parallel` and `watch`. `command -v` only looks a name up. `watch` and `env -S` run a string, which is inspected as a payload. `find -exec` inspects its whole command. A receiver after a fetch is read the same way; a receiver that cannot be resolved asks, as in `curl ... | $X`. This list cannot be complete: another wrapper, `ssh host '...'`, `su -c`, `flock`, an interpreter's own body such as `python -c`, text from any producer but `echo` and `printf` (`cat x | bash`), and a fetch or a literal that reaches the shell through a second pipe (`curl x | tee f | sh`) are not inspected. Text in a heredoc body is inspected line by line, so a prose line that starts with `(rm -rf ~` or `if rm -rf ~` is refused, as one that starts with `rm -rf ~` already was.

**Payload scanning**: the payload of `bash|sh|zsh|dash|ksh|fish -c '...'` and of `eval ...` is tokenized and checked with the same rules, up to three nested levels. A payload that cannot be inspected (unbalanced quotes, a bare variable expansion, deeper nesting) is denied. `source <file>` and `. <file>` are allowed; `eval "$(curl ...)"` is still remote execution.

**Text on standard input**: a shell that reads its commands from standard input runs the text it gets there, so that text is a payload too (#1029): a here-string (`bash <<< '...'`, `<<< '...' bash`) and what an `echo` or `printf` writes into the pipe (`echo '...' | bash`, also behind a wrapper or as `$SHELL`). `echo 'rm -rf /' | bash` is denied like `bash -c 'rm -rf /'`, and `echo 'git stash clear' | bash` asks. The shell must read its commands there: it has no `-c`, and no script operand unless `-s` makes the operands its arguments, so `echo x | bash script.sh` is not inspected. The text is the producer's words after quote removal. Single quotes keep an expansion for the shell to run, so `echo '$X' | bash` is denied like `bash -c '$X'`. An `echo` with a backslash is read with and without its escapes, because bash's `echo` leaves them alone and the `echo` of zsh and dash applies them. `printf` formats only `%s` and `%%`, and the escapes `\n`, `\t`, `\\`, `\"` and `\'`. Text that cannot be known statically asks: an expansion (`echo "$CMD" | bash`), another conversion or another escape. A substitution that fetches (`echo "$(curl ...)" | bash`) is remote execution. A redirection does not keep the text from the shell (#1033): Claude Code runs a command in bash or zsh, and with a pipe zsh (MULTIOS, on by default) writes standard output to the pipe as well as to the file, and reads the pipe before a file or a here-string. So `echo 'rm -rf /' > f | bash`, `echo 'rm -rf /' >&2 | bash` and `echo 'rm -rf /' | bash < f` are denied, and every here-string of the shell is inspected. A receiver that cannot be resolved (`echo ... | $X`) asks when the text would be refused or would ask. As for a fetch, the splitter does not tell a pipe from `;` or `&&`, so `echo 'rm -rf /'; bash` is denied too.

**Variable command heads**: outside a payload, a command head that is a variable (`$X`, `${X}`) is replaced by the value of an earlier assignment in the same command, so `X=rm; $X -rf ~` is denied like `rm -rf ~`. `X=value`, `export`, `declare`, `local`, `readonly` and `typeset` count as assignments; `unset X`, an array and `declare -a|-A|-n|-l|-u` forget the value. `${X:-word}` and its `-`, `:=` and `=` forms fall back to a literal word, so `${SHELL:-/bin/sh} -c 'rm -rf /'` is denied like `/bin/sh -c 'rm -rf /'`. An untracked `$SHELL` or `$BASH` names a shell by definition and gets the shell's own decision.

**Unresolved command heads**: any other variable, any other `${...}`, and a `$(...)` or backtick head at any depth may still be `rm` or a shell. The guard asks if `rm` would be denied or asked on the arguments, or if a shell would deny or ask on the operand of a flag ending in `c`, as in `$X -c 'rm -rf /'` and `$(which bash) -c 'rm -rf /'`. `$EDITOR notes.md`, `"$PYTHON" x.py`, `$TAR -cf "$archive" dir` and `$(date)` stay allowed. Commands such as `$CC -c "$src"` and `$GREP -c 'rm -rf /' log` also ask: an unresolved head cannot be told from a shell, and an ask costs one approval. An expansion followed by a path (`$X/bin/rm`, `$(dirname "$0")/rm`) is matched on its basename instead.

**Over-budget input**: a command longer than `DCG_TOKENIZER_MAX_BYTES` (16384 bytes) is not tokenized. A line-based regex scan denies the deny-tier shapes (recursive `rm` of `/`, a top-level directory, `/private/<dir>`, `/Users/<name>`, `/home/<name>`, `~` or `$HOME`, in either order of flag and target, and on `.ps1` the drive and share shapes; a fetch piped to an interpreter; `chmod 777`; a push to `main`, `master` or `develop`; `gh repo delete`; `gh api -X DELETE repos/<owner>/<repo>`) and asks when the text contains a keyword of any ask arm, a `git push` with no refspec, because its target is not known, or a command name that cannot be resolved with a recursive flag (`$X -rf ~`). The scan resolves no path, so any other recursive `rm` asks through the `rm -r` keyword, below a temp root too. A `--dry-run` or `-n` push is skipped. The scan reads the text with `\` continuations joined and quoted spans that hold whitespace blanked, so `echo "git push origin main"` is allowed; a side effect is that `rm -rf "/my data"` asks rather than denies. A line keeps its spans when it holds a substitution, a shell wrapper word, a `-...c` flag before a quote, a pipe into a shell (`echo '...' | bash`, also behind a wrapper, as `$SHELL`, or in a subshell or a group: `| (bash)`, `| { bash; }`, as for a fetch piped to a shell) or a shell word right before `<<<`, and a line that leaves a quote open ends the blanking for the rest of the input, so text in a multi-line string still matches. Anything else, such as a long `echo` chain, is allowed with a coarse-scan note. On `.ps1` every regex of this scan uses `RegexOptions.NonBacktracking` where the runtime has it (.NET 7 and later) and a 1 s timeout; a timeout asks.

**Logging**: one JSON line per `deny` or `ask` decision in `~/.claude/logs/dangerous-command-guard.log` (`CLAUDE_LOG_DIR` overrides the directory). Allow decisions are not logged.

**Behavior**:
- Returns JSON with `permissionDecision` `deny` or `ask` and a reason; a plain allow emits the minimal allow JSON
- Fail-closed: unparseable hook input is denied
- The work tree checks run `git status` / `git rev-parse` only after a command has matched an arm
- Timeout: 30 seconds on POSIX, raised from 5 s after a local run was cancelled at 5,018 ms and its Bash call ran unguarded (#1023); on Windows, shared with the other Bash guards inside the [dispatcher](#bash-guard-dispatcher-windows)

#### Absolute paths

A recursive `rm` of an absolute path, or of one spelled through `~/`, `$HOME/` or `${HOME}/`, gets one of three decisions (#1027). Each target is judged on its own, and a deny of any target wins over an ask.

| Target | Decision |
|---|---|
| `/`; a top-level directory (`/usr`, `/tmp`, `/Users`); on macOS also `/private/<dir>`, which `/tmp`, `/var` and `/etc` point to | deny |
| a home directory (`/Users/<name>`, `/home/<name>`, the hook's `$HOME`), a parent of `$HOME`, `~`, `$HOME` | deny |
| `.ps1` only: a drive root (`C:\`), `C:\<dir>`, `C:\Users\<name>`, a network share (`\\server\share`) or its top-level directory | deny |
| a path strictly below a session temp root: `/tmp/claude-<uid>`, `/private/tmp/claude-<uid>`, the hook's `$TMPDIR`, the macOS per-user temp directory (`getconf DARWIN_USER_TEMP_DIR`); on `.ps1` also the .NET temp path | allow |
| any other absolute path, a temp root itself, `~/x` | ask |

The path is normalized first, so `//usr/./` is `/usr` and `/tmp/claude-501/../../etc` is `/etc`. When the path exists, the path it resolves to is judged as well: `<root>/link/` where `link` points to `/usr` is denied, and an allow needs the resolved path to stay below a root too. `rm` removes a link itself, so a last component is resolved only when a `/`, `.` or `..` ends the path; `rm -rf <root>/link` is allowed. A temp root that is itself in the deny tier, such as `TMPDIR=/tmp`, is not a root. A target in a variable other than `$HOME`, such as `"$TMPDIR/venv"`, is not resolved and is skipped, as before. Until #1027 every absolute path was denied, with the reason "at root directory"; the reason now names what matched.

#### Guard ask mode

Off unless asked for (#1094). With `CLAUDE_GUARD_ASK_MODE=resolve` in the `env` block of `settings.json`, an ask that the model can resolve by itself is not sent to the user: the Claude Code entry answers `deny`, with the reason, a line that tells the model not to ask the user but to remove the concern and run the command again, and the steps that remove it (the remedy). After those steps the same command, or the safer form the remedy names, is allowed by the existing rules. An ask without a remedy stays an ask. Unset, `ask`, or any other value: the guard asks as before.

The installer writes the switch only on request: `scripts/install.sh --guard-ask-mode <ask|resolve|auto>`, or `INSTALL_GUARD_ASK_MODE` for `install.sh`, `install.ps1`, `bootstrap.sh` and `bootstrap.ps1`. A reinstall without the option keeps the installed mode; `ask` removes it. `scripts/verify.{sh,ps1}` reports the installed mode (`guard ask mode: ...`).

| Mode | What the installer writes |
|---|---|
| `ask` (default) | Nothing. The installed `settings.json` is byte for byte the same as before #1094. |
| `resolve` | `env.CLAUDE_GUARD_ASK_MODE=resolve`. Auto mode stays disabled. |
| `auto` | `resolve`, plus `env.CLAUDE_GUARD_AUTO_PROFILE=1` and the auto mode profile: `permissions.defaultMode: "auto"`, no `permissions.disableAutoMode`, and an `autoMode` block with `classifyAllShell: true` and `soft_deny` rules: `"$defaults"` and the four guard ask categories without a remedy (recursive local delete, stash discard, remote ref delete, GitHub resource delete). A user's own `autoMode` entries are kept. `disableBypassPermissionsMode` stays. |

With the `auto` profile, and only when the hook input reports `permission_mode: "auto"`, the entries give no decision where they would allow, and for an ask without a remedy, so that the auto mode classifier judges the call: Claude Code skips the classifier on a hook `allow`. This holds for `dangerous-command-guard`, `merge-gate-guard` and both dispatchers; a deny stays a deny, and the Windows dispatcher merges deny > ask > no decision. The marker is needed because without `classifyAllShell` an allow rule such as `Bash(git stash:*)` runs a command that got no hook decision without the classifier (run on Claude Code 2.1.335).

| Rule family | `resolve` | `auto` profile, in auto mode |
|---|---|---|
| `git reset --hard`, `checkout -f` / `.` / `-- <path>`, `switch -f`, `restore` on a dirty tree | deny; stash with `--include-untracked` or commit, then run it again | same |
| the same, on a work tree that cannot be determined statically | deny; name the work tree with a literal path | same |
| `git clean -f` | deny; list with `git clean -n`, then stash with `--include-untracked` (`--all` with `-x`) or `rm` the listed paths | same |
| `git push --force` / `-f` / `+<ref>` | deny; use `--force-with-lease` | same |
| `find -delete`; `rm` through `xargs`, `parallel` or `find -exec` | deny; list the matches, then `rm` them by name | same |
| an unresolved command head that would be `rm` or a shell; a fetch into an unresolved receiver; shell text on standard input that cannot be inspected | deny; write the command name or the text literally | same |
| input over the tokenizer budget (and the `.ps1` coarse-scan timeout) | deny; split into shorter calls, not into a script | same |
| recursive `rm` of `.`, `..`, a glob over them, `.git`, the repository top level, a path outside the repository, or an absolute path outside the session temp roots | ask | classifier |
| `git stash drop` / `clear` | ask | classifier |
| `git push --delete` / `-d` / `<remote> :<ref>`, also with `--force` | ask | classifier |
| `gh <group> delete` / `delete-asset`, `gh api -X DELETE` | ask | classifier |
| every guard deny | unchanged | unchanged |
| a command every guard allows | allow | classifier |

A command with several asks gets the remedies only when each ask has one; otherwise it is an ask (classifier under the profile). The asks without a remedy have no step after which the same command is allowed: the guard asks about the command itself. The core guard CLI writes the remedy on stdout with exit 3 (see [Core guards](#core-guards)); the Codex entry adds it to its block reason in every mode.

What the mode never changes: `permissions.deny`, every guard block, the sandbox, the secret-read rules, and an install that does not ask for the mode. No `PermissionRequest` hook approves anything ([docs/design/permission-event-hooks.md](docs/design/permission-event-hooks.md)). What it removes is a person's review of the commands in the table: see [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md#appendix-b--guard-ask-mode). A refusal is logged as `deny` and a deferred ask as `defer` in the decision log.

##### Calls outside the Bash tool

The table above is about Bash commands. Three other kinds of call stop a session for a confirmation in the default profile, and no `permissions.allow` rule removes the confirmation (#1122). What each does per mode, from the Claude Code documentation as read on 2026-12-06 (`hooks`, `permission-modes`, `tools-reference`, `sandboxing`); none of it was run for this table:

| Call | `ask` and `resolve` | `auto` profile, in auto mode |
|---|---|---|
| A shell command started with the Monitor tool, such as an `until ...; do sleep 5; done` loop | Matched against the `Bash(...)` rules; the sandbox does not approve it automatically, so a loop that no rule matches prompts. The guard entries run on it, because a `PreToolUse` hook with a `Bash` matcher also runs on Monitor commands (Claude Code 2.1.314 or later). A guard `deny`, and the remedy of `resolve`, apply; a hook `allow` has no effect on a Monitor command. | classifier. An allow rule that names `Monitor` is set aside, and the entries give no decision as they do for Bash. |
| A write to a protected path: `.claude/settings.json`, `.claude/hooks`, `.claude/skills` and the like (the prompt names a safety check) | Prompt. The safety check runs before the allow rules, so an `Edit(...)` allow rule does not approve it. | classifier |
| A PowerShell tool command | Matched against the `PowerShell(...)` rules of the Windows profile. The guard entries do not run on it: both profiles register them with the matcher `Bash`, which does not cover the PowerShell tool. | classifier, through `classifyAllShell` alone |

What still prompts under the `auto` profile:

- A command that a `permissions.ask` rule matches. The Windows profile has 13 of them, for `gh api` writes in PowerShell; the POSIX profile has none.
- A PowerShell command that Claude Code flags `could not fully check your permission rules`. No mode approves it automatically. The documentation does not list the commands that get the flag; a job started with `Start-Job` was reported to prompt on Windows (#1122), and whether the flag is the cause is not confirmed. Rewording the command is the way out: see `reference/command-construction`.
- Any call after the classifier has blocked 3 calls in a row or 20 in the session: auto mode pauses and Claude Code prompts again.

### 3. Merge Gate Guard (PreToolUse)

*Hard-blocks `gh pr merge` when any PR check is failing, pending, or cancelled — eliminates the rule drift that lets failing CI rationalizations slip through in long-running batch workflows.*

**Purpose**: Enforces the "ABSOLUTE CI GATE" rule from `global/CLAUDE.md` at the Bash tool boundary: a deterministic hook gate that catches drift where the model occasionally rationalizes failing checks as "unrelated", "infrastructure", or "pre-existing". The merge method (`--squash`, `--merge`, `--rebase`) is not checked since #964; the repository's merge settings decide it.

**Trigger**: on POSIX, `Bash` tool calls containing `gh pr merge`, through the handler's `if` rule `Bash(*gh pr merge*)`. The leading wildcard keeps `bash -c`, `env` and `command` forms in scope (#996). On Windows, the [dispatcher](#bash-guard-dispatcher-windows) routes any command containing `gh` to it.

**Files**: `adapters/claude/hooks/merge-gate-guard.sh`, `adapters/claude/hooks/merge-gate-guard.ps1` (Claude Code entries); the rule is in `core/guards/merge-gate-guard.sh`, `core/guards/merge-gate-guard.ps1` (see [Core guards](#core-guards))

**Logic**:
1. Scope gate: only process `gh pr merge` commands (all others pass through).
2. Extract PR number from positional integer, URL form (`https://github.com/owner/repo/pull/N`), or anywhere after `gh pr merge`. Allow if no PR number is found (interactive mode).
3. Extract `--repo` / `-R` value if present.
4. Invoke `gh pr checks <PR> --json bucket,name,state` (with `-R` if specified).
5. Parse the JSON array. Allowed buckets: `pass` and `skipping`. Anything in `fail`, `pending`, `cancel`, or unknown buckets blocks the merge.
6. Deny reason includes every non-passing check name with its bucket and state, plus a reminder not to rationalize failures.

**Allow policy**: A check qualifies as passing if its `bucket` is `pass` or `skipping`. The `skipping` bucket covers checks intentionally skipped (e.g. `paths-ignore` matches) and is treated as neutral, the same way GitHub itself does for branch protection rules.

**Fail policy**: **Fail-OPEN** on `gh` CLI errors. Unlike `dangerous-command-guard`, this hook allows the merge when:
- `gh` CLI is not installed
- `gh pr checks` returns a non-zero exit code (e.g. transient network error, auth failure, unresolvable PR)
- The JSON response cannot be parsed
- The PR has no checks configured at all

A diagnostic is written to stderr in each fail-open case so the user can see why the gate did not run. The rationale is that this hook is a "best-effort gate", not a "hard fail on tool unavailability" — server-side branch protection rules remain as the authoritative gate, so a transient failure here should not permanently block user work.

**Behavior**:
- Returns JSON with `permissionDecision: "deny"` listing every non-passing check
- Fail-open on any gh CLI error; diagnostics written to stderr
- Timeout: 30 seconds on POSIX, which also covers its external API call (`gh pr checks` has a 10 s budget of its own). On Windows it has no budget of its own: it runs inside the [dispatcher](#bash-guard-dispatcher-windows) and gets whatever remains of the shared 25 s after the guards ahead of it
- Cross-platform: `merge-gate-guard.sh` and `merge-gate-guard.ps1`

**Configuration**:
```json
{
  "type": "command",
  "if": "Bash(*gh pr merge*)",
  "command": "~/.claude/hooks/merge-gate-guard.sh",
  "timeout": 30
}
```

**Example deny response**:
```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": "Merge blocked by ABSOLUTE CI GATE: PR #100 has non-passing checks: Build Linux [fail/FAILURE], Build Windows [pending/IN_PROGRESS]. Wait for all checks to pass before merging — never rationalize a failure as unrelated, infrastructure, or pre-existing."
  }
}
```

### 4. Memory Hooks

*Gate and observe the shared memory repository. The installers register these hooks only where memory sync is set up (#1024); a machine without it does not start them at all.*

To turn them on after setting up `~/.claude/memory-shared` by hand, re-run the installer. `scripts/install.sh`, `bootstrap.sh`, `scripts/install.ps1` and `bootstrap.ps1` decide on every run, from the repository profile, so a reinstall also turns them off again once the directory is gone.

| Hook | Event | Behavior |
|------|-------|----------|
| `memory-write-guard` | PreToolUse `Edit\|Write` | Validates an Edit or Write under `~/.claude/memory-shared/memories/` before it reaches disk: a structure, secret or owner-configuration failure denies, an injection finding only warns. A validator that could not run does not count as passed: the write is allowed, as for the guard's other failures of its own (#521), with a note that names the check (#1045). Allows every other path. Timeout 30 s. |
| `memory-integrity-check` | SessionStart | Prints a short `[memory]` health summary from local metadata, with no network call |
| `memory-access-logger` | PostToolUse `Read` (async) | Logs the path of each read under the shared memory tree. On POSIX, the `if` rule `Read(~/.claude/**/memor*/**)` starts it only for memory directories, including a project memory symlink (#996). |

See [docs/MEMORY_SYNC.md](docs/MEMORY_SYNC.md) for operations and [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md) for why these stay.

### 5. Session-End Housekeeping (SessionEnd)

*Keeps your project permission rules clean without manual intervention.*

**`prune-permission-rules`** removes `permissions.allow` entries that can never match again from the project's `settings.local.json` (#923). It fails open: any parse, classification or IO error leaves the file byte-identical.

### Core guards

The rules of the four command guards live in `core/guards/` (#1077): `dangerous-command-guard.{sh,ps1}`, `merge-gate-guard.{sh,ps1}`, and the Windows-only `bash-sensitive-read-guard.ps1` and `shell-env-secret-guard.ps1`. A core guard takes a command string, not a hook payload, and gives one verdict: allow, block or ask, with a reason. The installers copy them to `~/.claude/hooks/guards/`, and for Codex CLI to `~/.codex/hooks/guards/`.

The Claude Code hook of the same name in `adapters/claude/hooks/` reads the payload, sources (bash) or dot-sources (PowerShell) the core guard into its own process, and answers in Claude Code's JSON. It looks for the core guard in `guards/` beside itself (installed) and then in `../../../core/guards/` (repository). The settings files register the entries only, so the registered commands are unchanged. The decision log `dangerous-command-guard.log` is written by the Claude entry, not by the core guard.

Run directly, a core guard is a CLI:

```
bash core/guards/dangerous-command-guard.sh '<command>' [<cwd>]
bash core/guards/merge-gate-guard.sh '<command>'
pwsh -NoProfile -File core/guards/<guard>.ps1 '<command>' [<cwd>]
```

| Exit code | Verdict | Output |
|-----------|---------|--------|
| 0 | allow | Nothing, or a note for the model on stdout (`shell-env-secret-guard` warning, `merge-gate-guard` pending-timeout downgrade) |
| 2 | block | The reason on stderr, never empty |
| 3 | ask | The reason on stderr, never empty (`dangerous-command-guard` only); the remedy on stdout when the ask has one ([Guard ask mode](#guard-ask-mode)), else nothing |

A missing command argument, an error, or an end without a verdict exits 2 with a reason. `<cwd>` is used only by `dangerous-command-guard` and defaults to the current directory. The CLI writes no decision log. `tests/hooks/test-core-guards.sh` and `tests/hooks/test-core-guards.ps1` pin this contract.

The Codex CLI entry `adapters/codex/hooks/pre-tool-use.{sh,ps1}` (#1078) runs the core guards as CLIs and answers Codex with exit codes only: 0 with no output to allow, 2 with the reason on stderr to block, and an ask as a block whose reason adds that the user has to run the command, because a Codex hook cannot ask. When the ask has a remedy, a line before that note gives it: "To go on without the user, remove the concern and run the command again:" and the steps (#1094), with or without `CLAUDE_GUARD_ASK_MODE`. The `.sh` entry runs `dangerous-command-guard` and `merge-gate-guard`, the `.ps1` entry all four, as the Claude Code registrations do on each platform. A note that comes with an allow is dropped, and the decision log is not written. It is installed to `~/.codex/hooks/` (or `$CODEX_HOME/hooks/`) when the installer takes Codex CLI: `--tools codex`, or by default when `codex` is found on the machine; see [docs/guides/CODEX.md](docs/guides/CODEX.md).

### Hook Response Format

All PreToolUse hooks must output JSON to stdout and exit with code 0:

**Allow response**:
```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "allow"
  }
}
```

**Deny response**:
```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": "Reason for blocking"
  }
}
```

**Ask response** (Claude Code prompts the user and shows the reason):
```json
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "ask",
    "permissionDecisionReason": "Reason for confirming"
  }
}
```

**Input**: Hooks receive tool input as JSON via stdin. Use `jq` to extract fields:
```bash
INPUT=$(cat)
CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty')
```

**Exit codes**: Always exit 0 when returning JSON. The decision (allow/ask/deny) is conveyed
through the `permissionDecision` field, not through the exit code.

## Project Hooks (project/.claude/settings.json)

`project/.claude/settings.json` registers no hook: it holds permission rules
only (#1040). The formatter below is owned by the plugin
(`plugin/hooks/hooks.json`); see [docs/hooks-ownership.md](docs/hooks-ownership.md).

### 1. Auto Formatting (PostToolUse)

*Never worry about code style — every edit is automatically formatted in your language's standard style.*

**Purpose**: Automatically run language-specific formatters after file modifications

**Supported languages and tools**:

| Extension | Formatter | Installation |
|-----------|-----------|--------------|
| `.py` | black + isort | `pip install black isort` |
| `.ts`, `.tsx`, `.js`, `.jsx`, `.json`, `.md` | prettier | `npm install prettier` |
| `.cpp`, `.cc`, `.h`, `.hpp` | clang-format | `brew install clang-format` |
| `.kt`, `.kts` | ktlint | `brew install ktlint` |
| `.go` | gofmt | Included with Go installation |
| `.rs` | rustfmt | Included with Rust installation |

**Behavior**:
- Skips if tool is not installed (no error)
- Timeout: 30 seconds

## Permission Settings

Deny rules defined in `global/settings.json` and `global/settings.windows.json`
block direct tool access to sensitive files:

```json
{
  "permissions": {
    "deny": [
      "Read(.env)",
      "Read(.env.*)",
      "Read(**/.env)",
      "Read(**/secrets/**)",
      "Read(**/credentials/**)",
      "Read(**/*.pem)",
      "Read(**/*.key)",
      ...
    ]
  }
}
```

Since #964 these `Read(...)` rules are the whole file-channel sensitive-file
control: a `Read` deny also blocks Edit and Write on the same path (Claude Code
2.1.228+), and the rules feed the Bash sandbox read-deny on macOS and Linux.
Both are relative to the working directory for `**/` patterns, so home
credential files have their own `~/` rules; see
[Secrets outside the working directory](ENFORCEMENT.md#secrets-outside-the-working-directory).

The Windows profile also carries a narrow `permissions.allow` list for native
`PowerShell(...)` read-only discovery commands. It covers common inspection
verbs such as `Get-ChildItem`, `Test-Path`, `Select-Object`, `Select-String`,
and `Write-Output`, plus read-only `git` and `gh` commands. The allowlist is
intended to reduce repeated confirmation prompts for routine local inspection;
it is not a general bypass profile.

The Windows profile intentionally keeps these guardrails:

- `permissions.defaultMode` remains `default`.
- `disableBypassPermissionsMode` and `disableAutoMode` remain `disable`.
  Only an install that asks for the `auto` [guard ask mode](#guard-ask-mode)
  changes `defaultMode` and drops `disableAutoMode`, on both profiles.
- No broad `PowerShell(*)` rule is allowed.
- Direct content reads such as `Get-Content`, file mutation cmdlets, remote
  execution cmdlets, and state-changing `gh` commands are not allowlisted.
- Sensitive-file deny rules stay in place.

`tests/scripts/test-windows-settings-parity.sh` gates this contract in CI. It
fails on unexpected drift in top-level settings keys, shared `env` values,
`permissions.deny`, or the Bash `permissions.allow` surface, while keeping the
Windows-only PowerShell allowlist and POSIX-only CA-bundle environment variables
as explicit platform exceptions.

`skipDangerousModePermissionPrompt` only suppresses the extra dangerous-mode
launch warning. It does not widen `permissions.allow`, and it does not override
the installed profile's bypass/auto-mode disable settings.

### Over-length commands and the parse limit

A single Bash/PowerShell command that exceeds the harness command-parser limit
(observed at ~965 bytes; harness-internal and not configurable here) cannot be
parsed, so it cannot match any `permissions.allow` rule and falls back to a
manual prompt. This is distinct from the hooks' own 16384-byte tokenizer budget
(`DCG_TOKENIZER_MAX_BYTES`), which is a downstream performance guard, not the
cause of the prompt.

Decisions for this repo:

- **Do not widen the allow-list to escape the prompt.** A rule like
  `Bash(pwsh -File:*)` would auto-approve execution of *any* script file — the
  allow-list grammar cannot scope by path
  (`scripts/schemas/settings-json.schema.json`) — which would defeat the narrow
  Windows profile above. Accept a one-time prompt for the wrapper invocation
  instead.
- **No hook mitigation.** The parse limit is upstream of the hook layer; a hook
  cannot pre-empt or override the harness fallback, so this is out of scope.
- **Prevention is the lever.** Keep single commands short and extract long logic
  to a script — see
  `project/.claude/reference/workflow/command-construction.md`.

## Windows Support (PowerShell)

### Overview

Every hook has a PowerShell (`.ps1`) equivalent for native Windows support without Git Bash. Windows also runs two guards that have no `.sh` twin, `bash-sensitive-read-guard.ps1` and `shell-env-secret-guard.ps1`, because macOS and Linux cover those reads with the Bash sandbox read-deny, for the files [listed in ENFORCEMENT.md](ENFORCEMENT.md#secrets-outside-the-working-directory), and Windows has no OS sandbox.

| Configuration | File |
|---------------|------|
| **macOS/Linux** | `global/settings.json` (runs `.sh` hooks via bash) |
| **Windows** | `global/settings.windows.json` (runs `.ps1` hooks via `pwsh`) |

### How It Works

The `install.ps1` script automatically:
1. Copies `settings.windows.json` as `~/.claude/settings.json`
2. Installs all `.ps1` hook scripts to `~/.claude/hooks/`

Hook commands use `pwsh -NoProfile -File` for fast, profile-independent execution:
```json
{
  "type": "command",
  "command": "pwsh -NoProfile -File ~/.claude/hooks/memory-integrity-check.ps1",
  "timeout": 5
}
```

### Bash Guard Dispatcher (Windows)

*Single entry point for every Bash guard on Windows, in place of one hook registration per guard, in two stages.*

**Purpose**: Each registered hook is its own `pwsh -NoProfile` process. Before
the dispatcher (#895), one Bash tool call started 15 of them, one per guard.
Process start dominates the cost (~350 ms each, measured) while the guard logic
itself costs ~13 ms. The dispatcher pays the process cost once, reads stdin
once, imports `CommonHelpers` once, and invokes only the guards whose command
family is present in the tool input. Since #964 it fronts four guards, and
since #1041 most calls do not pay the process cost at all.

**First stage** (`bash-guard-dispatcher.sh`, #1041): Claude Code runs every
hook command in Git Bash, so the first stage is sourced into that process and
decides there, with builtins only, whether any guard rule could match the
call. If one could, it hands the payload to the second stage,
`bash-guard-dispatcher.ps1`. If none can, it writes the same plain `allow` the
second stage would have written and ends. In one print-mode session of 12 Bash
calls on Claude Code 2.1.330, the nine calls the first stage answered took a
median of 40 ms and the three it handed on 589 to 683 ms, while the `pwsh`
dispatcher registered on its own took a median of 641 ms for the same twelve.
On 7,746 recorded Bash commands the first stage answered 65% itself.

The first stage is coarser than every guard behind it, on purpose: it may send
a harmless command on, and must never keep one from the guards that a guard
would deny, ask about or annotate. It matches the words the guards' rules name
(`rm`, `push`, `reset`, `curl`, the shells, the secret file names and so on)
and any `$` or backtick, since an expansion can stand for any command, after
undoing the spellings a shell undoes: line continuations, backslashes and
quotes inside a word. An empty or unreadable payload, one over 8 KiB, and one
whose layout is not the compact JSON Claude Code writes all go to the second
stage, which fails closed. The stage decides nothing a guard decides, and the
guard suites put each of their deny and ask cases to it, so a guard rule whose
word it does not know fails CI.

It is not an `if` rule because of how `if` behaved on 2.1.330: a handler holds
one rule, and neither `{a,b}` nor `|` joins two words in it; two handlers that
share a command string both run when both match; and a command with an
unresolved `$VAR`, a `$(...)` or a backtick starts every `if` handler whatever
its pattern. One rule per guard word would have started one `pwsh` per rule at
once, for the quarter of Bash calls that contain a `$`.

**Registration**: `global/settings.windows.json` registers one hook on the
`Bash` matcher, with `timeout: 30`. Its command,
`. ~/.claude/hooks/bash-guard-dispatcher.sh`, sources the first stage, and the
first stage starts `bash-guard-dispatcher.ps1`. POSIX registers its two `.sh`
guards individually, because a `bash` process is cheap to start and there is
nothing to consolidate. `bash-guard-dispatcher.sh` is therefore not a POSIX
twin of the `.ps1`: the two files are the two stages of the one Windows
dispatcher. The `.sh`/`.ps1` parity audit in
`.github/workflows/validate-hooks-doc.yml` exempts `*-dispatcher.*`, as an
execution strategy rather than a policy guard. A POSIX install deploys the
file with the other `.sh` hooks and never runs it. A Linux container that
mounts a Windows `~/.claude` does run it: it finds no `pwsh` there and runs
the POSIX guards itself. The shell that runs the hook command need not be
bash: sourced by another shell, such as the dash that `sh` is on Debian, the
stage first re-executes `~/.claude/hooks/bash-guard-dispatcher.sh` under bash,
with the payload still on standard input (#1054). Before that it stopped at a
syntax error there and no Bash guard ran. It needs a `bash` on `PATH`; without
one the hand-over fails and the hook gives no decision. Under bash the
hand-over is one test of a variable and starts no process. See
[docs/CLAUDE_DOCKER_CONTRACT.md](docs/CLAUDE_DOCKER_CONTRACT.md).

**Routing table**: the prefilter is deliberately *coarser* than each guard's own
filter. It skips a guard only when its command family is definitely absent, and
every guard then re-applies its own precise filter. Too narrow would silently
disable a guard; too wide costs a few milliseconds.

| Routed when | Guards | Fail policy |
|-------------|--------|-------------|
| always | `dangerous-command-guard`, `bash-sensitive-read-guard` (Windows-only), `shell-env-secret-guard` (Windows-only) | closed |
| command contains `gh` | `merge-gate-guard` | open |

**Fail policy**: `closed` means a crash in that guard **denies** the call, because
a security gate must never fail silently open. `open` means a crash warns
through `additionalContext` and allows, and is reserved for a gate whose
authoritative check lives elsewhere: for `merge-gate-guard`, server-side branch
protection. Unparseable hook input is fail-closed for the dispatcher as a whole,
matching `dangerous-command-guard`, the strictest guard it fronts.

**Decision merge**: `deny` > `ask` > `allow`, the precedence Claude Code itself
applies across PreToolUse hooks. Any deny wins; otherwise every `ask` is merged
into one `ask` whose reason lists each guard's reason.

**Time budget**: 25 s internally, inside the harness's 30 s `timeout`. When the
internal budget runs out the dispatcher does not truncate silently: it names
every guard it skipped in `additionalContext`. The individually-registered POSIX
guards have no equivalent internal budget, where a harness timeout is fail-open
and therefore invisible (see [Timeout occurring](#timeout-occurring)). The
`Edit|Write` matcher has the same internal budget in
[its own dispatcher](#edit-guard-dispatcher-windows).

### Edit Guard Dispatcher (Windows)

*Single entry point for the `Edit|Write` guards on Windows.*

**Purpose**: the same process-cost problem as the Bash dispatcher, on the matcher
that fired most often. Before #964 one file operation started three
`pwsh -NoProfile` processes. Measured then on this profile, 5 runs each with the
same payload: the three-process chain p50 1,068 ms (spread 21 ms) against the
dispatcher's p50 410 ms (spread 36 ms), a 62% reduction (#920).

**Registration**: `global/settings.windows.json` registers
`edit-guard-dispatcher.ps1` as the only hook on the `Edit|Write` matcher, with
`timeout: 30`. POSIX registers `memory-write-guard.sh` directly and never names
a dispatcher. `edit-guard-dispatcher.sh` is the twin of the `.ps1`, with the
same routing table and decisions, for one place only: claude-docker rewrites
the Windows command to it when it mounts a Windows `~/.claude` into a Linux
container, which has no `pwsh` (#1114). Like every dispatcher it is left out of
the hook counts. The dispatcher stays although
it routes a single guard since #964, so a later file-channel guard needs no new
registration.

**Routing table**:

| Routed when | Guard | Fail policy |
|-------------|-------|-------------|
| `Edit`/`Write` and path contains `memory-shared` | `memory-write-guard` | open |

**Prefilter**: `memory-write-guard` shells out to `validate.sh`,
`secret-check.sh` and `injection-check.sh`, and its own gate accepts nothing
outside `$HOME/.claude/memory-shared/memories/*.md`. The prefilter matches the
coarse `memory-shared` substring instead, keeping every path the guard could act
on while skipping the subprocess cost for ordinary edits. The validators are
bash scripts, and the guard runs them with the bash that ships with git, not
the first `bash` on PATH: in a PowerShell process on Windows that one is
usually `C:\Windows\System32\bash.exe`, the WSL launcher, which cannot open a
Windows path (#1045).

**Ordering**: the routing table also supports a `shortCircuit` flag, so that a
deny from one guard can hide the target from the guards after it. The harness
runs later hooks even after a denial, so only a dispatcher can enforce an order
(#424, #521, #920). No guard uses it since #964.

**Fail policy**: unparseable hook input is fail-open with a diagnostic for the
dispatcher as a whole, matching `memory-write-guard`, which must not block
legitimate work because of its own failure (#521). The fail-closed policy it
replaced existed for the sensitive-file guard that #964 removed.

**Time budget**: 25 s internally, inside the harness's 30 s `timeout`, with the
same no-silent-truncation rule as the Bash dispatcher.

**Payload delivery**: as with the Bash dispatcher, the payload reaches each guard
through the process-lifetime cache in `Read-HookInput`
(`adapters/claude/hooks/lib/CommonHelpers.psm1`), not through a parameter — no guard
declares a `param()` block, so the `-HookInput` argument lands in `$args` and is
ignored. `tests/hooks/test-edit-guard-dispatcher.ps1` asserts the deny *reason*,
not just the decision, because a broken cache would still produce a deny.

**Standalone contract**: every guard still accepts an optional `-HookInput`
parameter carrying the already-parsed payload and falls back to reading stdin
when it is absent, so each guard runs standalone and its own test suite is
unaffected. Guards are invoked with `&`, never dot-sourced, so a guard's `exit`
terminates only that guard.

**Coverage guard**: `tests/scripts/test-windows-hooks-parity.sh` expands the
dispatcher registration into its routed guard names before diffing against the
POSIX registrations, so a guard dropped from the routing table fails CI. Its
`WIN_ONLY_ALLOW` set lists the two Windows-only guards, `bash-sensitive-read-guard`
and `shell-env-secret-guard`.

**Measured effect** (before #964, when the Bash matcher carried 15 guards): an
accidental revert produced an A-B-A-B sequence, so the payoff of the Bash
dispatcher can be read off real sessions rather than a bench. `PreToolUse:Bash`
hook durations from all local transcripts:

| Phase | Dates | Bash configuration | n | median | p90 | p99 | vs P0 |
|-------|-------|--------------------|--:|-------:|----:|----:|------:|
| P0 | .. 2026-07-26 | 15 individual hooks | 9,072 | 828 ms | 951 ms | 1,462 ms | - |
| P1 | 07-28 .. 07-31 | dispatcher prototype | 2,991 | 424 ms | 1,067 ms | 1,972 ms | **-48.8%** |
| P2 | 08-01 .. 08-05 | 15 individual hooks | 37,061 | 908 ms | 1,272 ms | 3,089 ms | +9.7% |
| P3 | 2026-08-06 .. | dispatcher (shipped) | 12,656 | 534 ms | 1,117 ms | 1,564 ms | **-35.5%** |

The `Edit|Write|Read` matcher of that time is the control. No transition touched
it and it stays flat across all four: 415 / 437 / 448 / 426 ms over 34,625 runs.
Session load or machine state would have moved both channels together, so the
Bash channel's two-fold swings are attributable to hook topology.

Two cautions for anyone re-running this. **Segment by phase.** A naive
before-and-after split at 2026-07-27 reports roughly no improvement, because P2
lands in the "after" bucket. **P1 was never in this repository**: the dispatcher
first shipped here on 2026-08-06 (#895). P1 is a local prototype whose guard-side
half had been reverted by 2026-08-01, leaving the dispatcher unwireable until
#895 replaced that approach; see the `Read-HookInput` entry in `CHANGELOG.md`.
A measurement taken from an unshipped local prototype has to be re-confirmed
after the change actually lands.

### PowerShell Hook Scripts

| Hook | File | Description |
|------|------|-------------|
| Bash Guard Dispatcher | `bash-guard-dispatcher.ps1` | Second stage of the Bash dispatcher: runs the Bash guards in one process. The first stage is `bash-guard-dispatcher.sh` |
| Edit Guard Dispatcher | `edit-guard-dispatcher.ps1` | Runs the `Edit\|Write` guards in one process |
| Dangerous Command Guard | `dangerous-command-guard.ps1` | Denies irreversible operations and asks before destructive ones |
| Merge Gate Guard | `merge-gate-guard.ps1` | Blocks `gh pr merge` while any check is not green |
| Bash Sensitive Read Guard | `bash-sensitive-read-guard.ps1` | Windows-only: blocks secret reads through the shell (`cat .env`) |
| Shell Env Secret Guard | `shell-env-secret-guard.ps1` | Windows-only: blocks printing secret-bearing environment variables |
| Memory Write Guard | `memory-write-guard.ps1` | Validates writes to the shared memory repository |
| Memory Integrity Check | `memory-integrity-check.ps1` | Memory-sync health summary at session start |
| Memory Access Logger | `memory-access-logger.ps1` | Logs reads of shared-memory files |
| Prune Permission Rules | `prune-permission-rules.ps1` | Prunes dead `permissions.allow` entries on session end |

### Key Differences from Bash Hooks

| Feature | Bash (`.sh`) | PowerShell (`.ps1`) |
|---------|-------------|---------------------|
| JSON parsing | `jq` (external dependency) | `ConvertFrom-Json` (built-in) |
| Pattern matching | `grep -qE` | `-match` operator |
| HTTP requests | `curl` | `Invoke-WebRequest` |
| Timestamps | `date +"%Y-%m-%d"` | `Get-Date -Format` |

### Prerequisites

- **PowerShell 7+** (`pwsh`): Recommended for full compatibility
  ```powershell
  winget install Microsoft.PowerShell
  ```
- **Execution Policy**: Must allow running local scripts
  ```powershell
  Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
  ```

### Troubleshooting (Windows)

#### "File cannot be loaded because running scripts is disabled"
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

#### Hooks not executing
1. Verify `pwsh` is installed: `pwsh --version`
2. Verify JSON syntax: `Get-Content ~/.claude/settings.json | ConvertFrom-Json`
3. Check hook files exist: `Get-ChildItem ~/.claude/hooks/*.ps1`
4. Restart Claude Code

#### "pwsh is not recognized"
Install PowerShell 7+: `winget install Microsoft.PowerShell`

---

## Customization

### Disabling Hooks

To disable a specific hook, remove or comment out the corresponding entry.

### Adding New Hooks

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|Write",
        "type": "command",
        "command": "your-command-here",
        "timeout": 30
      }
    ]
  }
}
```

### Matcher Patterns

| Pattern | Description |
|---------|-------------|
| `*` | All tools |
| `Bash` | Bash tool only |
| `Edit\|Write` | Edit or Write tools |
| `Read` | Read tool only |

## Troubleshooting

### Hook is not executing

1. Verify JSON syntax: `cat settings.json | python3 -m json.tool`
2. Check file location: `~/.claude/settings.json` or `.claude/settings.json`
3. Restart Claude Code

### Timeout occurring

Increase the `timeout` value (unit: seconds, max: 300).

**A PreToolUse timeout is fail-open.** When a hook exceeds its budget the
harness cancels it and the tool call proceeds; the hook never gets to deny. An
under-budgeted *security* guard is therefore silently skipped rather than
enforced, which is the opposite of what the guard exists to do. Budget
generously and read a timeout as a coverage gap, not as noise.

Timeouts appear in the session transcript as a `hook_cancelled` attachment
carrying `timedOut: true` next to `timeoutMs` and the actual `durationMs`. A
user-pressed Esc also produces `hook_cancelled` but without those two fields,
so the two causes are distinguishable.

Contention, not guard logic, produces the tail, and it takes out a whole
matcher at once: before #964, when `Edit|Write|Read` carried three guards, every
timeout observed locally on it arrived in a burst of three with near-identical
durations, meaning all three guards of a single tool call were killed at the
same deadline and that call ran unguarded. Budget for the matcher's worst case,
not its median.

| Matcher | Registered | Timeout | Why |
|---------|-----------|---------|-----|
| `Edit\|Write` | `memory-write-guard` on POSIX; `edit-guard-dispatcher.ps1` on Windows | 30 s | Fail-open makes a skipped guard worse than a slow one. Measured before #964 with three guards on `Edit\|Write\|Read`: median 429 ms and p99 1,020 ms over 35,276 local runs, worst case 11,141 ms (#897). |
| `Bash` | `dangerous-command-guard` and, for calls containing `gh pr merge`, `merge-gate-guard` on POSIX; the Bash dispatcher (`bash-guard-dispatcher.sh`, then `bash-guard-dispatcher.ps1`) on Windows | 30 s | On the old 5 s budget a local `dangerous-command-guard` run was cancelled at 5,018 ms and its Bash call ran unguarded (#1023). `merge-gate-guard` makes a network call. The Windows dispatcher has a 25 s internal guard budget plus process-start slack, and names any guard it had to skip instead of truncating silently. The one timeout covers both of its stages. |

### Formatter not working

Verify the formatter is installed:
```bash
which black
which prettier
which clang-format
```

## Git Hooks: Pre-push Protected Branch Guard

*Prevent invalid commits and accidental pushes to main or develop — requires pull request workflow for protected branches.*

> **Note**: These are standard git hooks under `.git/hooks/`, not Claude Code event hooks. They run from git itself, regardless of whether Claude Code is active.

**Install**: `./hooks/install-hooks.sh` (or `.\hooks\install-hooks.ps1` on Windows)

**Installed inventory**:

| Hook | Source | Purpose |
|------|--------|---------|
| `pre-commit` | `hooks/pre-commit` | Runs `scripts/validate_skills.sh` when staged `SKILL.md` files change |
| `commit-msg` | `hooks/commit-msg` | Validates Conventional Commits format, attribution bans, and emoji bans through `hooks/lib/validate-commit-message.sh` |
| `pre-push` | `hooks/pre-push` | Blocks protected-branch direct pushes and optional preflight/traceability checks |

**Purpose**: Block direct pushes to protected branches (`main`, `develop`)

**Protected branches**: `main`, `develop`

**How it works**:
1. Git invokes the hook before pushing, passing remote info via stdin
2. The hook extracts the target branch from each ref being pushed
3. If the target branch matches a protected branch, the push is blocked with an error message
4. The error message guides the user to use the feature-branch + pull request workflow

**Behavior**:
- Exits with code 1 to block the push when targeting a protected branch
- Exits with code 0 to allow the push for non-protected branches
- Bypass: `git push --no-verify` skips this hook, and no Claude Code hook denies `--no-verify` since #964. A Claude-driven push to a protected branch is still denied by `dangerous-command-guard`, with or without the flag; GitHub branch protection is the server-side gate.

**Cross-platform**:

| File | Runtime | Install behavior |
|------|---------|------------------|
| `hooks/pre-push` | bash / Git Bash | Installed as `.git/hooks/pre-push` by both installers |
| `hooks/pre-push.ps1` | PowerShell 7+ | PowerShell parity implementation; not copied directly into `.git/hooks/pre-push` |

---

## References

- [Claude Code Hooks Official Documentation](https://code.claude.com/docs/en/hooks)
- [Settings Official Documentation](https://code.claude.com/docs/en/settings)

<!-- BEGIN AUTO-GENERATED HOOKS -->

<!-- This section is regenerated by scripts/gen-hooks-md.sh.
     Do not edit by hand — your changes will be overwritten.
     To update: edit the leading comment block of the
     relevant `adapters/claude/hooks/*.sh` script and re-run the
     generator. -->

## Auto-Generated Hook Catalog

The catalog below is built from the leading comment block
of each hook script under `adapters/claude/hooks/`. It is the
authoritative listing — the hand-written sections elsewhere
in this document provide narrative context but defer to
this catalog for the canonical hook inventory.

### Index

| Hook | Hook Type | PowerShell |
|---|---|---|
| [`bash-guard-dispatcher.sh`](#bash-guard-dispatcher) | PreToolUse (Bash) | dispatcher stage |
| [`dangerous-command-guard.sh`](#dangerous-command-guard) | PreToolUse (Bash) | yes |
| [`edit-guard-dispatcher.sh`](#edit-guard-dispatcher) | PreToolUse (Edit|Write) | dispatcher twin |
| [`memory-access-logger.sh`](#memory-access-logger) | PostToolUse (Read) | yes |
| [`memory-integrity-check.sh`](#memory-integrity-check) | SessionStart (sync) | yes |
| [`memory-write-guard.sh`](#memory-write-guard) | PreToolUse (Edit|Write) | yes |
| [`merge-gate-guard.sh`](#merge-gate-guard) | PreToolUse (Bash) | yes |
| [`prune-permission-rules.sh`](#prune-permission-rules) | SessionEnd | yes |

_Total: 6 bash hooks, 6 with PowerShell counterparts._

_Dispatcher scripts, not counted as hooks: 2._

### Hook Details

### bash-guard-dispatcher

_File:_ `bash-guard-dispatcher.sh`

_Anchor:_ `#bash-guard-dispatcher`

Decides in the hook's own bash process whether a Bash call needs the guards, as the first stage of the Windows Bash dispatcher.

| Field | Value |
|---|---|
| Hook Type | PreToolUse (Bash) |
| Trigger / Matcher | Bash |
| Exit codes | 0 (always - the decision travels in the JSON payload) |
| Response format | hookSpecificOutput with hookEventName |
| Fail policy | anything this stage cannot read as a Bash payload goes to bash-guard-dispatcher.ps1, which fails closed |
| PowerShell counterpart | none: `bash-guard-dispatcher.ps1` is the next stage of the same dispatcher |
| Source | `adapters/claude/hooks/bash-guard-dispatcher.sh` |

### dangerous-command-guard

_File:_ `dangerous-command-guard.sh`

_Anchor:_ `#dangerous-command-guard`

Denies irreversible shell operations and asks before destructive local ones.

| Field | Value |
|---|---|
| Hook Type | PreToolUse (Bash) |
| Trigger / Matcher | Bash |
| Exit codes | 0 (always — decision is in JSON) |
| Response format | hookSpecificOutput with hookEventName |
| PowerShell counterpart | present (`dangerous-command-guard.ps1`) |
| Source | `adapters/claude/hooks/dangerous-command-guard.sh` |
| Core guard | `core/guards/dangerous-command-guard.sh` |

### edit-guard-dispatcher

_File:_ `edit-guard-dispatcher.sh`

_Anchor:_ `#edit-guard-dispatcher`

Runs the guards of the Edit|Write routing table on POSIX, as the twin of edit-guard-dispatcher.ps1.

| Field | Value |
|---|---|
| Hook Type | PreToolUse (Edit|Write) |
| Trigger / Matcher | Edit|Write |
| Exit codes | 0 (always - the decision travels in the JSON payload) |
| Response format | hookSpecificOutput with hookEventName |
| Fail policy | fail-open with a diagnostic, as memory-write-guard (#521) |
| PowerShell counterpart | twin: `edit-guard-dispatcher.ps1` is the same dispatcher for Windows |
| Source | `adapters/claude/hooks/edit-guard-dispatcher.sh` |

### memory-access-logger

_File:_ `memory-access-logger.sh`

_Anchor:_ `#memory-access-logger`

Logs Claude Code Read tool calls targeting memory files (path only).

| Field | Value |
|---|---|
| Hook Type | PostToolUse (Read) |
| Trigger / Matcher | Read |
| Exit codes | 0 (always — this is a passive logger; failure must NOT affect tool flow) |
| Response format | empty stdout (PostToolUse cannot influence the past tool call) |
| PowerShell counterpart | present (`memory-access-logger.ps1`) |
| Source | `adapters/claude/hooks/memory-access-logger.sh` |

### memory-integrity-check

_File:_ `memory-integrity-check.sh`

_Anchor:_ `#memory-integrity-check`

Prints a brief memory health summary at SessionStart. Reads ~/.claude/memory-shared/ metadata only -- no network, no validators.

| Field | Value |
|---|---|
| Hook Type | SessionStart (sync) |
| Trigger / Matcher | sync |
| Exit codes | 0 always (SessionStart must never block the session) |
| Response format | — |
| PowerShell counterpart | present (`memory-integrity-check.ps1`) |
| Source | `adapters/claude/hooks/memory-integrity-check.sh` |

### memory-write-guard

_File:_ `memory-write-guard.sh`

_Anchor:_ `#memory-write-guard`

Validates Claude Code Edit/Write tool calls targeting memory files BEFORE disk write.

| Field | Value |
|---|---|
| Hook Type | PreToolUse (Edit|Write) |
| Trigger / Matcher | Edit|Write |
| Exit codes | 0 (always — decision is encoded in JSON response) |
| Response format | hookSpecificOutput with hookEventName "PreToolUse" |
| PowerShell counterpart | present (`memory-write-guard.ps1`) |
| Source | `adapters/claude/hooks/memory-write-guard.sh` |

### merge-gate-guard

_File:_ `merge-gate-guard.sh`

_Anchor:_ `#merge-gate-guard`

Blocks gh pr merge commands when any PR check is not passing.

| Field | Value |
|---|---|
| Hook Type | PreToolUse (Bash) |
| Trigger / Matcher | Bash |
| Exit codes | 0 (always — decision is in JSON) |
| Response format | hookSpecificOutput with hookEventName |
| Fail policy | FAIL-OPEN on gh CLI errors. If gh is missing, unauthenticated, |
| PowerShell counterpart | present (`merge-gate-guard.ps1`) |
| Source | `adapters/claude/hooks/merge-gate-guard.sh` |
| Core guard | `core/guards/merge-gate-guard.sh` |

### prune-permission-rules

_File:_ `prune-permission-rules.sh`

_Anchor:_ `#prune-permission-rules`

Prunes permissions.allow entries that can never match again from the project-scope settings.local.json

| Field | Value |
|---|---|
| Hook Type | SessionEnd |
| Trigger / Matcher | — |
| Exit codes | 0=always (fail-open; teardown is never blocked) |
| Response format | none (lifecycle event, no JSON output needed) |
| Fail policy | fail-open - any parse, classification, or IO error leaves the file byte-identical |
| PowerShell counterpart | present (`prune-permission-rules.ps1`) |
| Source | `adapters/claude/hooks/prune-permission-rules.sh` |

<!-- END AUTO-GENERATED HOOKS -->
