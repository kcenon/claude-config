# Install Behavior

`bootstrap.sh`, `bootstrap.ps1`, `scripts/install.sh`, and
`scripts/install.ps1` preserve local customizations across re-installs by
recording SHA-256 manifests for managed install trees.

## Tool Selection

Since #1083 the installers set up the shared tree once and an adapter for each
chosen tool on top of it:

| Part | Location | Installed for |
|------|----------|---------------|
| Shared tree: `instructions.md`, `rules/`, `skills/` | `~/.agents/` | every tool selection |
| Claude Code adapter | `~/.claude/` (and a project's `.claude/`) | `claude` |
| Codex CLI adapter | `$CODEX_HOME`, default `~/.codex/` | `codex` |

| Entry point | Choose the tools | Remove one tool |
|-------------|------------------|-----------------|
| `scripts/install.sh` | `--tools claude,codex` or `INSTALL_TOOLS=claude,codex` | `--uninstall <tool>` or `UNINSTALL_TOOL=<tool>` |
| `scripts/install.ps1` | `-Tools claude,codex` or `$env:INSTALL_TOOLS` | `-Uninstall <tool>` or `$env:UNINSTALL_TOOL` |
| `bootstrap.sh` | `--tools claude,codex` or `INSTALL_TOOLS` | (use `scripts/install.sh` in the clone) |
| `bootstrap.ps1` | `$env:INSTALL_TOOLS` | (use `scripts/install.ps1` in the clone) |

There is no prompt for it. Without a selection the installers take the tools
found on the machine: a tool counts when its command (`claude`, `codex`) is on
`PATH` or when this repository installed it before (its install manifest
exists). When none is found the selection is `claude`, which is what an
install did before. On a machine with Codex CLI on `PATH` an unattended install
without a selection therefore now installs the Codex adapter too; pass
`--tools claude` to keep the old result.

Further rules:

- The legacy names stay: `--codex` and `INSTALL_CODEX=y` mean `claude,codex`,
  `--codex-only` and `INSTALL_CODEX=only` mean `codex`, `INSTALL_CODEX=n` means
  `claude`. `--tools` and `INSTALL_TOOLS` win over them.
- `install.sh` and `bootstrap.sh`: an install type given with `--type` or
  `INSTALL_TYPE` adds `claude` to a detected selection, because the install
  type is a Claude Code choice. `install.ps1` asks for the install type only
  when `claude` is selected.
- The Codex hook entry needs `jq` on POSIX. A detected Codex without `jq` is
  skipped with a warning; an explicit one stops the run before anything is
  written.
- With `codex` alone nothing under `~/.claude` is written and the Claude Code
  CLI check and the language prompts do not run. The shared tree is rendered
  for `CONTENT_LANGUAGE`, else the policy an earlier Claude Code install
  recorded in `~/.claude/settings.json`, else `english`, so that a Codex run
  does not re-render the file `~/.claude/CLAUDE.md` imports.
- `verify.sh --tools claude,codex` (`verify.ps1 -Tools`) checks the shared tree
  and each named adapter and prints one line per tool:
  `Shared tree (~/.agents): N checks, in sync: N, different: 0, missing: 0`.
  Without `--tools` it checks the tools whose install manifest exists, else
  `claude`. The checks of the repository and of `~/.claude` run only with
  `claude`.

The shared tree is copied, not linked: a link under `~/.agents` would need
developer mode or elevation on Windows, and `verify` catches a copy that
drifted from the source.

Not in the shared tree: the guard scripts. The design table of
[tool-neutral-layout.md](design/tool-neutral-layout.md#installed-locations)
lists `~/.agents/guards/`, but each adapter still runs its own copy of
`core/guards/` (`~/.claude/hooks/guards/`, `~/.codex/hooks/guards/`); moving
them would change the hook paths Claude Code runs. See Stage 9 Results there.

## Uninstall One Tool

`scripts/install.sh --uninstall codex` (or `claude`) removes one adapter by its
install manifest and leaves `~/.agents/` and the other tool's files in place:

- Each file the manifest tracks is deleted when its bytes are still the ones
  the installer wrote. A file edited since the install is kept, reported as
  `Kept (edited since the install): <key>`, and stays in the manifest; the
  manifest is deleted when it tracks nothing more. Directories left empty are
  removed, the tool's home directory itself is not.
- `codex`: `config.toml` stays once it holds a hook trust record or was there
  before the install; only the template nobody changed is removed. A
  `hooks.json`, `AGENTS.md` or `rules/default.rules` the installer did not
  write stays, and the run warns when such a `hooks.json` still registers the
  removed entry.
- `claude`: the global install under `~/.claude`. `settings.json` has no
  manifest key and registers the hooks just removed, so it is moved to
  `settings.json.uninstalled`; copy back any key of your own. Files the
  installer never wrote (session data, `settings.local.json`), project and
  enterprise installs, `~/.config/ccstatusline`, npm packages and the memory
  sync scheduler (`--uninstall-memory-sync`) are not touched.

To remove the shared tree as well, delete the files listed in
`~/.agents/.install-manifest.json` and the manifest; no installer option does
it, because every tool reads it. To start over from a clean install, use
[Clean Install](#clean-install) instead.

## Clean Install

A reinstall keeps every file edited since the install and every file of
yours at a path the installer writes, and `--uninstall` keeps them too.
`scripts/clean-install.sh` (#1112) backs them up, removes them, and installs
again:

```bash
scripts/clean-install.sh --dry-run --tools claude,codex --type 1   # the list only
scripts/clean-install.sh --tools claude,codex --type 1             # asks, then runs
scripts/clean-install.sh --yes --tools claude --type 1 --reset-settings
```

```powershell
.\scripts\clean-install.ps1 -DryRun -Tools claude,codex
.\scripts\clean-install.ps1 -Tools claude,codex
```

| `clean-install.sh` | `clean-install.ps1` | Meaning |
|--------------------|---------------------|---------|
| `--tools LIST` | `-Tools LIST` | The tools to install, passed to the installer; without it, the tools found on the machine |
| `--yes` | `-Yes` | Do not ask. `--yes` also goes to `install.sh`, which then takes its defaults (install type 3, which installs into the current directory too, unless `--type` says otherwise); `install.ps1` still reads its answers from the input |
| `--dry-run` | `-DryRun` | Print what would be backed up and removed; change nothing |
| `--backup-dir DIR` | `-BackupDir DIR` | The backup of this run, which must not exist or be empty |
| `--reset-settings` | `-ResetSettings` | Remove `~/.claude/settings.json` too, so your own keys are not carried over |
| `--type`, `--guard-ask-mode`, `--codex`, `--codex-only` | (none) | Passed to `install.sh`; the environment variables of either installer reach it too |

The run:

1. Finds what is installed. A target counts as installed when its install
   manifest exists. The targets cleaned are every one found installed and
   every one the install selects; the shared tree always. A tool found
   installed but left out of `--tools` loses what this repository installed
   for it and is not installed again; the list says so. A tool this
   repository never installed is left alone unless the install selects it,
   even when files of its own sit at paths the installer writes (Codex CLI
   keeps `config.toml`, `AGENTS.md` and `rules/default.rules` there).
2. Prints the list and asks. `--dry-run` stops after the list. Without
   `--yes` and without a terminal it stops before any change and says why.
3. Copies each file it will remove, and `settings.json`, to the backup
   directory: by default `~/.agents/backups/clean-install-<timestamp>/`, with
   `claude/`, `codex/` and `agents/` below it, each file under its path
   relative to `~/.claude`, the Codex home or `~/.agents`. If one copy fails,
   nothing is removed.
4. Removes, for each target cleaned: every file its manifest tracks, edited
   or not, and the manifest; when the target is installed again, every file
   at a path the installer writes, tracked or not, since the installer's
   version takes its place; `<path>.claude-config` beside any of them,
   `.full-suite-active` and `settings.json.uninstalled[.<timestamp>]`; the
   directories this leaves empty, never the target's root. A target that is
   not installed again keeps a file at an installer path that its manifest
   does not track, such as a `config.toml` of yours that the Codex installer
   kept, and the list names it under Left in place.
5. Runs the installer with the remaining options, then `verify`, and exits
   with the status of `verify`.

The paths the installer writes come from the installer itself: the script
runs it once with install type 1 into a scratch `HOME` and `CODEX_HOME` under
the temp directory and takes the keys of the manifests it writes there, so the
list cannot drift from the installer. That run gets a stub `claude` command,
no npm packages and no memory sync, so it downloads nothing and writes nothing
outside the scratch directory. It takes as long as an install.

Kept: every file the manifests and that path set do not name, such as
`~/.claude.json`, `~/.claude/projects/`, `~/.claude/skills/synced/`, plugins,
history, logs, skills, hooks and other files of yours at other paths,
`~/.codex/auth.json` and Codex sessions, history and logs. A path with a
symbolic link in it is left in place and named in the list. Not touched
either: project and enterprise installs, the memory sync scheduler,
`~/.config/ccstatusline` and npm packages.

`settings.json` of Claude Code is backed up and left for the installer, which
rebuilds it from the template and carries your own keys over (`model`,
`theme`, ...; [Machine-local settings keys](#machine-local-settings-keys)), as
a reinstall does. With `--reset-settings` it is removed too, and the new one
holds only the template. When Claude Code is cleaned but not installed again
(installed, but left out of `--tools`), `settings.json` is backed up and
removed whatever the options, because it registers the hooks just removed;
`--uninstall claude` moves it aside for the same reason.

Codex CLI: `config.toml` and `hooks.json` are written new, so the hook trust
records Codex kept in `config.toml` are gone. Start `codex`, open `/hooks` and
trust the `PreToolUse` hook again, or the guards do not run. Copy any other
key of yours back from `codex/config.toml` in the backup.

There is no restore command. The backup is a plain copy; to put a file back,
copy it to the same path:

```bash
cp -p ~/.agents/backups/clean-install-<timestamp>/claude/CLAUDE.md ~/.claude/CLAUDE.md
```

A file put back that differs from the installed one is a local edit from then
on: the next install keeps it and `verify` reports it.

## Manifest

Locations:

- Shared tree: `~/.agents/.install-manifest.json`, keys relative to `~/.agents`
  (`instructions.md`, `rules/...`, `skills/...`). Every tool selection installs
  the whole tree through one function, so the prune of this root never removes
  a file another selection installed. After the copy the installer lists each
  file it kept because it was edited (`~/.agents: kept N locally edited
  file(s)`), and `verify` reports it as `DIFF`.
- Codex CLI adapter: `$CODEX_HOME/.install-manifest.json`
- Global install tree: `~/.claude/.install-manifest.json`
- Project install tree: `<project>/.claude/.install-manifest.json`
- Enterprise install tree: `<enterprise-dir>/.install-manifest.json`, where
  `<enterprise-dir>` is `C:\Program Files\ClaudeCode` on Windows,
  `/Library/Application Support/ClaudeCode` on macOS, and `/etc/claude-code`
  elsewhere. Reachable only through `scripts/install.ps1` or
  `scripts/install.sh` with install type 4 or 5; neither `bootstrap.sh` nor
  `bootstrap.ps1` deploys it.

  On POSIX the enterprise root is usually not writable by the installing user,
  so `install_enterprise` sets `MANIFEST_ELEVATE=sudo` and the manifest helper
  routes its copies, its `mkdir`, and the placement of the manifest through
  that prefix. `MANIFEST_ELEVATE` is empty everywhere else, and an empty value
  makes the helper collapse to running the command directly, so the global and
  project layers are unaffected. The merged manifest document is always built
  unprivileged in a temp file and only its final placement is elevated: reading
  the existing manifest needs no privilege, and keeping the JSON step out of
  `sudo` avoids the environment stripping its inline variables depend on. The
  deployed manifest is left mode 644 so a drift audit can hash it without
  elevation.

Format:

```json
{
  "schema": 1,
  "files": {
    "CLAUDE.md": "sha256-hex",
    "commit-settings.md": "sha256-hex",
    "conversation-language.md": "sha256-hex",
    "git-identity.md": "sha256-hex",
    "token-management.md": "sha256-hex",
    "hooks/dangerous-command-guard.sh": "sha256-hex",
    "skills/_internal/issue-work/SKILL.md": "sha256-hex"
  }
}
```

The manifest is written on successful managed copies and updated whenever
the installer replaces a file. It is created on first install and survives
across re-runs. Project manifests use paths relative to the project root
(`CLAUDE.md`, `.claude/rules/...`, `.claude/skills/...`), while global
manifests use paths relative to `~/.claude`. The enterprise manifest follows
the same rule, with keys relative to the enterprise dir (`CLAUDE.md`,
`rules/security.md`, `rules/compliance.md`).

Each root needs its own manifest file, not merely its own key prefix: the
global and enterprise trees both deploy a file whose key is `CLAUDE.md`, so a
shared manifest would have them overwrite each other's stored hash and every
later guarded copy would compare against the wrong baseline.

## Copy Decision

On each run, the installer compares three hashes per tracked file:

- `src_hash` — the hash of the incoming managed file or rendered output
- `dest_hash` — the hash of the current deployed file
- `stored_hash` — the hash recorded in `.install-manifest.json`

| Condition | Outcome |
|-----------|---------|
| destination missing | copy and record `src_hash` |
| `src_hash == dest_hash` | no copy; record `src_hash` if the stored hash differs or is missing |
| `dest_hash == stored_hash` and `src_hash != dest_hash` | silent upgrade; record `src_hash` |
| destination diverges from both | prompt user (keep / overwrite) |

The "diverges from both" case means the user has locally edited the
file after the last install. In interactive mode the installer prints
the diff (first 40 lines) and prompts:

```
  [k]eep local / [o]verwrite (default: keep):
```

Pressing `Enter` keeps the local file unchanged. The manifest is not
updated in this case, so subsequent re-installs will prompt again until
the user either overwrites or aligns their local file with an upstream
version. A file aligned by hand is recognized on the next run: its bytes equal
the source, so the stored hash is refreshed and the following upstream change
upgrades it silently.

`commit-settings.md` is guarded once. Since #1079 it has no template: the
content-language rule it rendered moved to `~/.agents/instructions.md`,
which has its own manifest, `~/.agents/.install-manifest.json`.

## Prune Decision

After the current managed set is copied, installers compare the manifest
against the current managed keys for that root.

| Condition | Outcome |
|-----------|---------|
| key is still in the current managed set | keep |
| key is absent, deployed file is missing | remove the stale manifest entry |
| key is absent, `dest_hash == stored_hash` | delete the removed managed file and remove the manifest entry |
| key is absent, `dest_hash != stored_hash` | preserve the local file and report it as locally edited |
| key points outside the install root | preserve and report as unsafe |

This is the deletion counterpart to guarded copy: repository removals are
propagated only when the deployed file still matches the last managed hash.
After a file is deleted or a stale entry is removed, each directory above it is
removed while it is empty, up to but never including the install root; the
first directory that still holds anything, such as a user file, stays.
The installers also carry a small retired-file ownership table for legacy
command files removed before directory manifests existed, and for
`hooks/known-issues.json`, which reached installs untracked. Those files are
seeded into the manifest only when their current bytes match a known
upstream hash; edited copies are preserved.

## Non-Interactive Override

For CI or unattended installs, the bootstrap entrypoints accept the same
prompt overrides as the clone installers. Use env vars when you want a
specific answer, or force every prompt's documented default:

```bash
# Pick the install type and accept every other default.
INSTALL_TYPE=3 bash bootstrap.sh

# Force bootstrap defaults. The bootstrap default install type is 1.
bash bootstrap.sh --yes
```

```powershell
# Pick the install type and accept every other default.
$env:INSTALL_TYPE = '3'; pwsh -File bootstrap.ps1

# Force bootstrap defaults. The bootstrap default install type is 1.
$env:FORCE_MODE = '1'; pwsh -File bootstrap.ps1
```

Recognized prompt overrides: `INSTALL_TYPE`, `PROJECT_DIR`,
`INSTALL_NPM`, `OVERWRITE`, `AGENT_LANGUAGE`, and `CONTENT_LANGUAGE`. The
tool selection (`INSTALL_TOOLS`, see Tool Selection) and the guard ask mode
(`INSTALL_GUARD_ASK_MODE`: `ask`, `resolve` or `auto`; see
[HOOKS.md](../HOOKS.md#guard-ask-mode)) are read without a prompt.
PowerShell also accepts `FORCE_MODE=1`, which is the `bootstrap.ps1`
equivalent of Bash `--yes`.

`scripts/install.sh` and `scripts/install.ps1` also read `CREATE_LOCAL`
(`y` or `n`) for the personal `CLAUDE.local.md` of a project install.
Without it the default is `y` on a first project install and `n` where the
project already has `.claude/.install-manifest.json`, so an unattended
reinstall does not put the template back into a project that removed it.

Manifest conflict resolution has a separate override:

```bash
BOOTSTRAP_FORCE=1 bash bootstrap.sh
```

```powershell
$env:BOOTSTRAP_FORCE = '1'; pwsh -File bootstrap.ps1
```

With `BOOTSTRAP_FORCE=1`, divergent manifest-tracked files are
overwritten and the manifest is refreshed. This flag does not select
answers for unrelated installer prompts.

## Toolchain Fallback

The POSIX path uses `python3` (or `python`) for JSON manipulation and
`shasum -a 256` or `sha256sum` for hashing. If none of these are
available on the system, the installer falls back to the previous
unconditional copy behavior for backwards compatibility.

PowerShell uses the built-in `Get-FileHash` and `ConvertTo-Json` /
`ConvertFrom-Json` cmdlets, so no additional dependencies are required
on Windows.

## Template Files

Some tracked files are rendered dynamically before the manifest copy
logic runs. Currently:

| Template | Output | Placeholders |
|----------|--------|--------------|
| `conversation-language.md.tmpl` | `conversation-language.md` | `{{AGENT_LANGUAGE_POLICY}}` → `English` / `Korean` |

The content-language templates (`core/instructions/global.md.tmpl`,
`core/instructions/project.md.tmpl` and the project rule
`project/.claude/rules/core/communication.md.tmpl`, generated from
`adapters/claude/rules/core/`) are rendered for `{{CONTENT_LANGUAGE_POLICY}}`
by `render_policy_tmpl` and `render_policy_tmpls_in_dir` in
`scripts/lib/install-prompts.sh` (`Invoke-PolicyTemplate` and
`Invoke-PolicyTemplatesInDir` in `scripts/lib/InstallPrompts.psm1`) before
their copy.

Render pipeline (`guarded_template_copy` in
`scripts/install-manifest.sh` and `Invoke-GuardedTemplateCopy` in
`scripts/install-manifest.ps1`):

1. Detect `.tmpl` source.
2. Substitute placeholders into a temp file (sed for POSIX,
   `-replace` for PowerShell).
3. Pass the temp file through the standard manifest copy decision
   (see "Copy Decision" above).
4. `src_hash` is computed from the **rendered output**, not the raw
   template, so the manifest reflects the user's policy choice.

Selecting a different policy on re-install produces a different
`src_hash`, which triggers a silent upgrade if the user has not
locally edited the file, or a "diverges from both" prompt otherwise.

On re-install, the language prompt seeds its defaults from the existing
`settings.json`: `.language` seeds `AGENT_LANGUAGE`, and
`.env.CLAUDE_CONTENT_LANGUAGE` seeds `CONTENT_LANGUAGE`. Explicit env
overrides still win, and the two values are seeded independently.

`settings.json` follows a different rule: it bypasses the manifest
entirely so policy attributes (`.language`,
`.env.CLAUDE_CONTENT_LANGUAGE`) are enforced on every install.
`update_claude_settings_json` / `Update-ClaudeSettingsJson` injects
the values and removes them when the policy returns to the default
("english"), keeping the file idempotent.

Bootstrap and clone installers publish `settings.json` together with the
runtime hooks it references. `bootstrap.sh` and `scripts/install.sh` stage
`global/settings.json`; `bootstrap.ps1` and `scripts/install.ps1` stage
`global/settings.windows.json`. Each path applies the language policy to
the staged file, deploys the required hook scripts and hook libraries, and
only then replaces `~/.claude/settings.json`. If hook deployment or
required runtime-library validation fails, the staged settings file is
removed and the existing `settings.json` is left unchanged.

The platform settings profiles are parity-gated in CI. Bash installers stage
`global/settings.json`; PowerShell installers stage `global/settings.windows.json`.
`tests/scripts/test-windows-settings-parity.sh` fails if top-level keys,
shared `env` values, `permissions.deny`, or the Bash `permissions.allow`
surface drift unexpectedly. The only documented exceptions are POSIX CA-bundle
environment variables and the Windows-only PowerShell read-only allowlist.

`git-identity.md` follows the same stage-then-copy shape. The installer copies
the repo file to a temp path, fills the `name:` and `email:` fields from
`git config --global`, and hands *that* to the guarded copy, so the manifest
records the bytes that were actually deployed. Seeding the deployed file
afterwards -- the pre-#916 order -- left the manifest describing content that
no longer existed, and every subsequent install then found a divergence it had
created itself and prompted the user to resolve it.

The substitution is anchored to the two field lines. A document-wide replace
also rewrote the sentence explaining what the placeholders are, and an
unanchored presence check would then match those tokens forever and report a
seeding that changed nothing.

## Tracked Files

The global manifest tracks guarded files under `~/.claude`, including:

- Core markdown files: `CLAUDE.md`, `commit-settings.md`,
  `conversation-language.md`, `git-identity.md`, `token-management.md`
- Runtime trees: `hooks/`, `hooks/lib/`, `scripts/`
- Catalog trees: `skills/`, `commands/`
- `.claudeignore`, deployed by all four full-install entry points. It is part
  of the `~/.claude/` subtree that `CLAUDE_DOCKER_CONTRACT.md` guarantees, so
  it is not optional; before #914 only `install.sh` deployed it and the
  verifiers reported a permanent `MISS` everywhere else.
- Optional in-tree artifacts when present, such as `policies/`

The project manifest tracks files relative to the project root, including
`CLAUDE.md`, `.claude/settings.json`, `.claude/rules/`,
`.claude/reference/`, `.claude/skills/`, `.claude/commands/`,
`.claude/agents/`, and `.claudeignore`.

The enterprise manifest tracks `CLAUDE.md` and `rules/` relative to the
enterprise dir. Two differences from the other two roots:

- **Prune does not run for this root.** Tracking exists so drift becomes
  visible; deleting files out of a managed-policy directory is a separate
  decision. A retired enterprise rule therefore stays on disk after it is
  removed from `enterprise/rules/`, as it did before tracking existed.
- **`BOOTSTRAP_FORCE=1` reaches this root too.** Since the tree is now
  manifest-tracked, a divergent enterprise policy file is overwritten without
  the keep/overwrite prompt under that variable, exactly as for the global and
  project trees.

Artifacts deployed outside those roots, such as `~/.tmux.conf` and
`~/.config/ccstatusline/settings.json`, remain outside manifest pruning.

## Machine-local settings keys

`~/.claude/settings.json` is the one deployed file with no manifest key. It is
published by staging the repo profile, injecting the language policy, and
moving the result over the destination -- deliberately, so the policy
attributes are enforced on every install rather than surviving as a stale local
value. Until #915 the blast radius was the whole file, and keys Claude Code
writes itself were reset by every reinstall with no warning.

The staged copy now takes machine-local keys from the deployed file first, so
the policy injection still runs last and still wins. Rules, in order:

| Key | Winner | Why |
|-----|--------|-----|
| `language`, `permissions`, `hooks` | repo profile, always | `language` is the install-time policy choice; `permissions` is security and `hooks` are the runtime guards `settings.json` points at, and neither may survive an intentional repo change as a stale local block |
| `effortLevel` | the deployed file | The profiles ship a default, but the in-app `/effort` control writes this key, so enforcing the profile would reset a choice the user just made |
| any other key the profile defines | repo profile | the profile has an opinion, so it is configuration rather than machine state |
| any key the profile does not define | the deployed file | `model`, `agentPushNotifEnabled`, `skipWorkflowUsageWarning`, and anything Claude Code adds later |
| `env` | merged one level, profile winning per key | a machine-local variable survives without letting a stale value shadow the profile |
| `env.MAX_TEAMS` | neither; dropped | the repo removed it (#969) and nothing reads it, so carrying it forward would keep dead configuration alive as "machine-local" |

`effortLevel` is the only entry in the runtime list, and adding to that list has
a cost worth stating plainly: a key on it is one the repo can no longer change
for existing installs. The alternative -- dropping `effortLevel` from both
profiles so the general rule covers it -- would change the shipped default for
new installs and is a product decision, not an installer one.

The run prints `machine-local settings keys preserved: ...` naming what it
carried, because the original defect was silence rather than loss. For the
same reason it prints `removed retired setting: ...` for each retired `env` key
it drops. The retired list (`SETTINGS_RETIRED_ENV_KEYS` in
`install-manifest.sh`, `$SettingsRetiredEnvKeys` in `install-manifest.ps1`)
holds only keys the repo profiles used to ship.

An unparseable deployed file is not fatal: nothing is carried and the publish
replaces it wholesale, which is the pre-#915 behaviour.

`disableClaudeAiConnectors` is a key the profiles leave out on purpose (#1014).
It turns off every claude.ai connector, not only the two that the profiles deny
by name (#1000), and a machine may use others. The deny entries remove the
connectors' tools but not their server instructions, which still reach every
session (about 1,900 characters for Claude Docs). On a machine that uses no
claude.ai connector, set `"disableClaudeAiConnectors": true` in
`~/.claude/settings.json`. The profile does not define the key, so every
reinstall carries it forward and names it in `machine-local settings keys
preserved: ...`. To use connectors again, remove the key from that file; a
connector that the profiles deny also needs its deny entry removed from both
profiles (`docs/TOKEN_OPTIMIZATION.md`, "Unused Tool Definitions").

## Backup and Hook Scripts

`scripts/backup.sh` and `scripts/backup.ps1` copy the user's settings files
from `~/.claude` into the repository. They do not copy the scripts under
`~/.claude/hooks/` (#1089): those are installed from
`adapters/claude/hooks/` and `core/guards/`, and a copy in `global/hooks/`
would be read by nothing. When `~/.claude/hooks/` exists, the backup
prints that hook scripts are not backed up and where an edit belongs.

An installed hook that was edited by hand is kept by the next install (see
Copy Decision) and reported as different by `verify.sh` and `verify.ps1`.
To keep the edit across machines, make it in the source file and
reinstall. `tests/scripts/test-backup-hooks.sh` and
`tests/scripts/test-backup-hooks.ps1` cover this.

## Repository Rename

#1085, the last stage of epic #1074, renames the repository from
`kcenon/claude-config` to `kcenon/common_harness` and the plugins from
`claude-config` and `claude-config-lite` to `common-harness` and
`common-harness-lite`. This section is the migration note for an install
made under the old names.

GitHub redirects the old URL after the rename: a clone, a marketplace entry,
a `raw.githubusercontent.com` download and `gh --repo kcenon/claude-config`
that name the old repository reach the new one. The redirect ends if a new
repository is ever created under the old name, so an old URL should be
replaced rather than relied on.

The change went to `develop`. The bootstrap one-liner downloads
`bootstrap.sh` from `main`, and `main` holds the old name until the next
release.

### Existing Clone

A clone keeps working through the redirect. To point it at the new URL
(not run against the renamed repository):

```bash
git -C ~/claude_config_backup remote set-url origin https://github.com/kcenon/common_harness.git
```

The clone directory keeps its name; see Kept Identifiers.

### Plugin

The plugin names use a hyphen where the repository name has an underscore.
`scripts/schemas/plugin-json.schema.json` allows `^[a-z0-9][a-z0-9-]*$`, and
`claude plugin validate` (Claude Code 2.1.336) warns that a plugin named
`common_harness` "is not kebab-case. Claude Code accepts it, but the
Claude.ai marketplace sync requires kebab-case". The marketplace name
`kcenon-plugins` holds no repository name and stays.

A plugin installed under the old name is not renamed in place. Remove it,
update the marketplace, and install the new name. These commands were not
run against the renamed marketplace:

```bash
claude plugin uninstall claude-config@kcenon-plugins      # or claude-config-lite@kcenon-plugins
claude plugin marketplace update kcenon-plugins
claude plugin install common-harness@kcenon-plugins       # or common-harness-lite@kcenon-plugins
```

For an install at project scope, add `--scope project` to the first and last
command; the key in the project's `.claude/settings.json` `enabledPlugins`
changes from `claude-config@kcenon-plugins` to
`common-harness@kcenon-plugins`. The marketplace keeps the old repository as
its source and reaches it through the redirect; to record the new source,
run `claude plugin marketplace remove kcenon-plugins` and
`claude plugin marketplace add kcenon/common_harness` instead of the update
(not run). A plugin skill is invoked with the plugin name as its prefix, so
`/claude-config:<skill>` becomes `/common-harness:<skill>`. No file in this
repository names the plugin in a skill prefix, a hook or a settings key.

### Kept Identifiers

These hold the old name on disk or in the environment of an existing
install. Renaming them would break the preservation of user edits, `verify`
or a reinstall, so they keep it:

| Identifier | Where | Why it stays |
|---|---|---|
| `<name>.claude-config` beside `hooks.json`, `AGENTS.md`, `config.toml` and `rules/default.rules` under `~/.codex` | `scripts/lib/codex-target.{sh,ps1}` | Earlier installs wrote these files, and `verify` looks for them by this name. |
| `# --- claude-config <hook> (prepended <date>) ---` | `hooks/install-hooks.sh` | The marker is in the merged git hooks of earlier installs; `tests/hooks/test-merge-installation.sh` pins it. |
| `~/claude_config_backup` (`INSTALL_DIR` default) | `bootstrap.sh`, `bootstrap.ps1`, `scripts/lib/safe-rm.sh` | Existing installs cloned there. The bootstrap reuses or replaces the directory it finds there, and the allow-list of `safe_rm_rf` names this directory for the clone; a new default would leave the old clone behind and clone a second one. |
| `claude-config Codex guards ...` (the `description` in `hooks.json`) | `scripts/lib/codex-target.{sh,ps1}` | The text is part of the installed `hooks.json`. Codex trusts a hook by a hash of its definition, and whether that hash covers the description was not checked, so the text stays: a rename must not make a reinstall ask for the hook to be trusted again. |
| `CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE` | `bootstrap.sh`, `bootstrap.ps1`, `tests/scripts/` | An environment variable name the tests set. |
| `CLAUDE_CONFIG_DIR` | `scripts/memory-sync.sh`, `tests/memory/` | Also Claude Code's own variable; it is not the repository name. |
| `claude-config` as a clone directory | `scripts/memory-sync.sh` (`~/Development/claude-config`), `project/.claudeignore` | A clone made before the rename keeps its directory name; the new name is probed and ignored beside it. |
| `/tmp/claude-config-*` | `tests/safe-rm-rf.sh` | A test fixture prefix, covered by the `/tmp/claude-*` allow-list entry. |

Dated records (`CHANGELOG.md` releases, the audit and review reports under
`docs/`, `scripts/memory-sync-issues/`, `.github/.issue-drafts/`) keep the
old name where they describe the past; their links point to the new URL.

### Repositories That Use This One

Found with `gh search code` on 2026-12-04; a code search can miss files.
None of them is changed by #1085.

- `kcenon/claude-docker`: see
  [CLAUDE_DOCKER_CONTRACT.md](CLAUDE_DOCKER_CONTRACT.md#repository-rename).
- `kcenon/claude_code_agent` (AD-SDLC): the plugin name `claude-config` is a
  literal in `src/project-initializer/AgentAssets.ts` and
  `agent-assets.manifest.json`, and `src/ad-sdlc-orchestrator/AdsdlcOrchestratorAgent.ts`
  looks for the plugin directory under that name; these need
  `common-harness`, or AD-SDLC stops finding the plugin once a user installs
  it under the new name. `src/ad-sdlc-orchestrator/types.ts`,
  `docs/claude-config-reference.md`, `docs/agent-assets.md`,
  `docs/architecture/v0.1-migration-guide.md` and `README.md` hold the old
  URL or plugin name.
- `kcenon/claude-memory`: issue links such as `kcenon/claude-config#517` in
  `README.md`, `scripts/install-hooks.sh`, `scripts/audit.sh` and
  `hooks/pre-commit`; they work through the redirect.
- `kcenon/kcenon`: the project entry in `portfolio/data/projects.json`.

## Regression Test

`tests/scripts/test-install-preserves-customization.sh` covers keep,
overwrite, force, prune, and retired-file seeding paths for the Bash
helper. `tests/scripts/test-install-manifest-helpers.sh` and
`tests/scripts/test-install-manifest-helpers.ps1` cover template copies,
tree copies, tracked prune, and settings mutation helpers.
`tests/scripts/test-install-tools.sh` and `tests/scripts/test-install-tools.ps1`
cover the tool selection, the shared tree, verify per tool and the uninstall of
one tool. `tests/scripts/test-clean-install.sh` and
`tests/scripts/test-clean-install.ps1` cover the clean install.

Run the focused Bash tests from the repository root:

```bash
bash tests/scripts/test-install-preserves-customization.sh
bash tests/scripts/test-install-manifest-helpers.sh
```

Run the PowerShell helper test where `pwsh` is available:

```powershell
pwsh -NoProfile -File tests/scripts/test-install-manifest-helpers.ps1
```

The Bash manifest tests are skipped on systems without `python3`/`python`;
on such systems the POSIX installer itself also falls back to unconditional
copy.
