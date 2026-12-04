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
it, because every tool reads it.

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
`INSTALL_NPM`, `OVERWRITE`, `AGENT_LANGUAGE`, and `CONTENT_LANGUAGE`.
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

## Regression Test

`tests/scripts/test-install-preserves-customization.sh` covers keep,
overwrite, force, prune, and retired-file seeding paths for the Bash
helper. `tests/scripts/test-install-manifest-helpers.sh` and
`tests/scripts/test-install-manifest-helpers.ps1` cover template copies,
tree copies, tracked prune, and settings mutation helpers.
`tests/scripts/test-install-tools.sh` and `tests/scripts/test-install-tools.ps1`
cover the tool selection, the shared tree, verify per tool and the uninstall of
one tool.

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
