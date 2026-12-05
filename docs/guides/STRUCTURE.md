# Repository Structure

Moved from the [README](../../README.md) so the entry page stays short. Korean: [STRUCTURE.ko.md](STRUCTURE.ko.md).

## Structure

<details>
<summary>Click to expand directory structure</summary>

```
claude_config_backup/
├── enterprise/                  # Enterprise settings (system-wide)
│   ├── CLAUDE.md               # Organization-wide policies
│   └── rules/                  # Enterprise rules
│       ├── security.md         # Security rules template
│       └── compliance.md       # Compliance rules template
│
├── core/                        # Tool-neutral source (epic #1074)
│   ├── instructions/           # Always-on instructions: global.md.tmpl, project.md.tmpl and their English renders (#1079)
│   ├── skills/                 # Shared skills, one directory per skill (#1080)
│   ├── agents/                 # One role file per agent: name, description, writes, instructions (#1081)
│   ├── rules/                  # Rules read on demand, with paths:, and reference/ documents (#1082)
│   └── guards/                 # Command guards: a command string in, allow/block/ask + reason out (#1077)
│       ├── dangerous-command-guard.sh/.ps1
│       ├── merge-gate-guard.sh/.ps1
│       ├── bash-sensitive-read-guard.ps1   # Windows-only
│       ├── shell-env-secret-guard.ps1      # Windows-only
│       └── lib/               # Libraries the bash guards source
│           ├── timeout-wrapper.sh
│           └── tokenize-shell.sh
│
├── adapters/                    # One adapter per tool (epic #1074)
│   ├── claude/
│   │   ├── agents/             # Claude Code settings per role (model, tools, ...), read by tools/gen_agents.py
│   │   ├── rules/              # Rules only Claude Code reads (communication, environment, session-resume)
│   │   ├── skills/             # Claude Code-only skills and the Claude Code parts of split shared skills (#1080)
│   │   └── hooks/              # Claude Code hooks, installed to ~/.claude/hooks/ — authoritative catalog: HOOKS.md
│   │       ├── *.sh/.ps1      # Entries: read the payload, run the core guard, answer in Claude Code JSON
│   │       └── lib/
│   │           └── CommonHelpers.psm1  # PowerShell shared module
│   └── codex/
│       ├── agents/             # Generated Codex agent files (<name>.toml); do not edit
│       ├── config/             # config.toml templates (POSIX, Windows); see docs/guides/CODEX.md
│       ├── rules/              # Codex command rules (default.rules)
│       └── hooks/              # Codex entry for the core guards (#1078); see docs/guides/CODEX.md
│
├── tools/                       # Build scripts (epic #1074)
│   ├── gen_agents.py           # Writes project/.claude/agents/ and adapters/codex/agents/ from core/agents/
│   ├── gen_rules.py            # Writes project/.claude/rules/, project/.claude/reference/ and the routing table from core/rules/
│   ├── gen_skills.py           # Writes global/skills/_internal/ and project/.claude/skills/ from core/skills/ and adapters/claude/skills/
│   └── compare-codex-port.sh   # Compares the guards of a hand-made Codex port with core/guards/ (#1078)
│
├── global/                      # Global settings backup (~/.claude/)
│   ├── CLAUDE.md               # Main configuration file
│   ├── settings.json           # Hook settings (macOS/Linux)
│   ├── settings.windows.json   # Hook settings (Windows PowerShell)
│   ├── commit-settings.md      # Commit/PR attribution policy
│   ├── VERSION_HISTORY.md      # Global config version history
│   ├── tmux.conf               # tmux auto-logging configuration
│   ├── ccstatusline/           # Status line configuration
│   │   └── settings.json      # Status line display settings
│   ├── scripts/                # Utility scripts
│   │   ├── statusline-command.sh/.ps1
│   │   └── weekly-usage.sh/.ps1
│   └── skills/                 # Global skills (user-invocable)
│       └── _internal/          # Claude Code copies, generated from core/skills/ and adapters/claude/skills/ (see Skills)
│           ├── _shared/        # Cross-skill helpers (invariants.md)
│           ├── branch-cleanup/ # Clean merged/stale branches
│           ├── ci-fix/         # CI failure remediation workflow
│           ├── doc-index/      # Generate documentation index files
│           ├── doc-review/     # Markdown document review
│           ├── evidence-pack/  # Assemble per-release evidence packages
│           ├── fleet-orchestrator/ # Fleet orchestration patterns
│           ├── harness/        # Agent team & skill architecture design
│           ├── implement-all-levels/ # Enforce complete implementation
│           ├── issue-create/   # Create GitHub issues (5W1H)
│           ├── issue-work/     # GitHub issue workflow automation
│           ├── memory-review/  # Review stale/flagged/duplicate memories
│           ├── pr-work/        # Fix failed CI/CD for PRs
│           ├── preflight/      # Pre-push CI preflight checks
│           ├── release/        # Automated release with changelog
│           ├── research/       # Research/literature review
│           ├── risk-control/   # Manage hazard/risk records (regulated track)
│           ├── sonar-fix/      # SonarCloud finding triage and fixes
│           ├── soup-inventory/ # Maintain SOUP (third-party) register
│           └── traceability/   # Bidirectional traceability matrix
│
├── project/                     # Project settings backup
│   ├── CLAUDE.md               # Project main configuration
│   ├── CLAUDE.local.md.template # Local settings template (not committed)
│   ├── VERSION_HISTORY.md      # Project config version history
│   ├── .mcp.json               # MCP server configuration template
│   ├── .mcp.json.example       # MCP configuration example
│   ├── claude-guidelines/      # Standalone guidelines (no .claude dependency)
│   └── .claude/
│       ├── settings.json       # Permission overrides (no hooks)
│       ├── settings.local.json.template  # Local settings template
│       ├── rules/              # Generated from core/rules/ and adapters/claude/rules/ by tools/gen_rules.py; do not edit
│       │   ├── coding/         # Coding standards
│       │   │   ├── essentials.md
│       │   │   └── cpp-specifics.md
│       │   ├── api/            # API & Architecture
│       │   │   ├── api-design.md
│       │   │   ├── architecture.md
│       │   │   ├── observability.md
│       │   │   └── rest-api.md
│       │   ├── compliance/     # Regulated-track rules (IEC 62304, ISO 13485, ISO 14971)
│       │   ├── workflow/       # Workflow & GitHub guidelines
│       │   │   ├── git-conflict-resolution.md
│       │   │   ├── github-issue-5w1h.md
│       │   │   ├── github-pr-5w1h.md
│       │   │   ├── build-verification.md
│       │   │   ├── ci-resilience.md
│       │   │   ├── performance-analysis.md
│       │   │   └── session-resume.md
│       │   ├── core/           # Core settings
│       │   │   ├── environment.md
│       │   │   └── communication.md
│       │   ├── project-management/
│       │   │   ├── build.md
│       │   │   ├── testing.md
│       │   │   └── documentation.md
│       │   ├── operations/
│       │   │   └── ops.md
│       │   └── tools/
│       │       └── gh-cli-scripts.md
│       ├── reference/          # Generated from core/rules/reference/; on-demand docs, never auto-loaded
│       │   ├── coding/         # anti-patterns.md, full coding rules, examples
│       │   ├── operations/     # full ops.md
│       │   ├── project-management/ # full testing.md and documentation.md, examples, templates
│       │   └── workflow/       # full ci-resilience.md, 5W1H examples, labels, automation, agent teams
│       ├── agents/             # Generated from core/agents/ by tools/gen_agents.py; do not edit
│       │   ├── analyst.md
│       │   ├── code-reviewer.md
│       │   ├── codebase-analyzer.md
│       │   ├── dependency-auditor.md
│       │   ├── documentation-writer.md
│       │   ├── qa-reviewer.md
│       │   ├── refactor-assistant.md
│       │   ├── structure-explorer.md
│       │   └── test-strategist.md
│       └── skills/             # Generated from core/skills/ by tools/gen_skills.py; do not edit
│           ├── coding-guidelines/
│           ├── security-audit/
│           ├── performance-review/
│           ├── api-design/
│           ├── project-workflow/
│           ├── documentation/
│           ├── ci-debugging/
│           ├── code-quality/   # User-invocable
│           ├── doc-update/     # User-invocable
│           ├── git-status/     # User-invocable
│           └── pr-review/      # User-invocable
│
├── scripts/                     # Automation scripts (all .sh have .ps1 counterparts)
│   ├── install.sh/.ps1         # Install to new system
│   ├── backup.sh/.ps1          # Backup current settings
│   ├── sync.sh/.ps1            # Sync settings
│   ├── verify.sh/.ps1          # Verify backup integrity
│   ├── validate_skills.sh/.ps1 # Validate SKILL.md files
│   └── gh/                     # GitHub CLI helper scripts (.sh/.ps1)
│       ├── cleanup_branches.sh/.ps1
│       ├── gh_issue_create.sh/.ps1
│       ├── gh_issue_comment.sh/.ps1
│       ├── gh_issue_read.sh/.ps1
│       ├── gh_issues.sh/.ps1
│       ├── gh_pr_create.sh/.ps1
│       ├── gh_pr_comment.sh/.ps1
│       └── gh_pr_read.sh/.ps1
│
├── hooks/                       # Git hooks
│   ├── pre-commit              # Pre-commit skill validation
│   ├── pre-push                # Pre-push protected branch guard
│   ├── pre-push.ps1            # Pre-push (PowerShell variant)
│   ├── commit-msg              # Commit message format validation
│   ├── install-hooks.sh/.ps1   # Hook installation script
│   └── lib/
│       ├── InstallerFetch.psm1
│       ├── installer-fetch.sh
│       ├── validate-commit-message.sh  # Shared validation library
│       ├── validate-language.sh
│       └── validate-traceability.sh
│
├── .github/
│   └── workflows/              # PR validation, scheduled drift checks, release automation
│
├── docs/                        # Design docs and guides
│   ├── branching-strategy.md   # Branch model, CI policy, release workflow
│   ├── CLAUDE_DOCKER_CONTRACT.md  # Integration contract with claude-docker (SSOT)
│   ├── install.md              # Installer flow, manifests, post-install verification
│   ├── SANDBOX_TLS.md          # Sandbox-aware TLS troubleshooting (gh, curl)
│   ├── TOKEN_OPTIMIZATION.md
│   ├── SKILL_TOKEN_REPORT.md
│   ├── CUSTOM_EXTENSIONS.md
│   ├── ad-sdlc-integration.md
│   ├── plugin-vs-global.md
│   ├── hooks-ownership.md
│   └── design/                 # Architecture design docs
│       ├── optimization-discoveries.md
│       ├── optimization-phases.md
│       └── command-optimization.md
│
├── plugin/                      # Claude Code Plugin (Beta)
│   ├── .claude-plugin/
│   │   └── plugin.json         # Plugin manifest
│   ├── agents/                 # Bundled agent definitions
│   ├── skills/                 # Standalone skills (no symlinks)
│   └── hooks/                  # Plugin hooks
│
├── plugin-lite/                 # Lightweight Plugin (Guardrails Only)
│   ├── .claude-plugin/
│   │   └── plugin.json         # Plugin manifest
│   └── skills/
│       └── behavioral-guardrails/
│           └── SKILL.md        # Single behavioral guardrails skill
│
├── tests/                       # Hook + skill golden corpus, regression runners
├── bootstrap.sh/.ps1            # One-line install script (also auto-installs Claude Code CLI)
├── VERSION_MAP.yml              # Single Source of Truth for component SemVers (see "Versioning" below)
├── COMPATIBILITY.md             # settings.json field stability matrix vs Claude Code releases
├── ENFORCEMENT.md               # Three-layer attribution / commit guard enforcement model
├── PREREQUISITES.md             # Tool list and per-platform install commands
├── THIRD_PARTY_NOTICES.md       # Upstream attribution for vendored snippets
├── README.md                    # Detailed guide (English)
├── README.ko.md                 # Detailed guide (Korean)
├── QUICKSTART.md                # Quick start guide
└── HOOKS.md                     # Hook configuration guide
```

</details>

## Target Layout

The tree above is the layout today. Epic #1074 (done) moved the sources to a tool-neutral tree under `core/` (instructions, rules, skills, agents, guards) with one adapter per tool under `adapters/`; the build scripts are under `tools/`, and the install and verify scripts stay under `scripts/`. The command guards are in `core/guards/` and the Claude Code hooks in `adapters/claude/hooks/` (#1077), which replace `global/hooks/`; the installed paths under `~/.claude/hooks/` did not change. The agent roles are written once in `core/agents/` (#1081): edit a role there and its Claude Code settings in `adapters/claude/agents/`, then run `python3 tools/gen_agents.py`, which writes `project/.claude/agents/` and `adapters/codex/agents/`. The instructions, the rules and the skills are described in the sections below. Generated files are not edited by hand: CI fails when one differs from what its script writes.

[docs/design/tool-neutral-layout.md](../design/tool-neutral-layout.md) holds the target tree, the installed locations per tool, the order of the stages, and the tool facts each choice rests on, with what is not verified yet.

## Always-on Instructions

Since #1079 the rules every session loads have one source, `core/instructions/`, and each tool gets its own entry file built from it. The former rules `core/principles.md`, `workflow/branching-strategy.md` and `workflow/git-commit-format.md` are gone from `project/.claude/rules/`; their text is now in the project instructions, and `communication.md` and `environment.md` keep only the lines that name a Claude Code feature.

| Source | Installed to | Claude Code reads it through | Codex CLI reads it through |
|---|---|---|---|
| `core/instructions/global.md.tmpl` | `~/.agents/instructions.md` | `@~/.agents/instructions.md` in `~/.claude/CLAUDE.md` | a copy at `~/.codex/AGENTS.md` (`--tools codex`) |
| `core/instructions/project.md.tmpl` | `AGENTS.md` in the project | `@AGENTS.md` in the project `CLAUDE.md` | `AGENTS.md`, read directly |
| `global/CLAUDE.md`, `global/commit-settings.md`, `global/conversation-language.md.tmpl` | `~/.claude/` | read directly | not read |
| `project/CLAUDE.md`, `project/.claude/rules/` | the project | read directly | not read |

The installers render the `.tmpl` files for the content-language policy of the install. `core/instructions/global.md`, `core/instructions/project.md` and `project/AGENTS.md` are the English renders, kept in the repository and checked against their templates by `tests/scripts/test-language-policy-drift.sh`. Claude Code reads a project's `AGENTS.md` by itself only when the project has no `CLAUDE.md`, so the template `CLAUDE.md` imports it, and `tests/scripts/test-shared-instructions.sh` checks that the import line is there.

## Rules Read on Demand

Since #1082 the rules that apply only to some files, and the reference documents, have one source, `core/rules/`: the rules by area (`api/`, `coding/`, `compliance/`, `operations/`, `project-management/`, `tools/`, `workflow/`) and the documents under `core/rules/reference/`. Each rule keeps its `paths:` and `alwaysApply: false` frontmatter in the shared file too; other tools read it as plain text, and the routing table is built from it. The three rules about Claude Code features (`core/communication.md`, `core/environment.md`, `workflow/session-resume.md`) are in `adapters/claude/rules/` and reach Claude Code only.

| Source | Installed to | Claude Code reaches it through | Codex CLI reaches it through |
|---|---|---|---|
| `core/rules/<area>/` | `.agents/rules/` in the project, `~/.agents/rules/` | `.claude/rules/` in the project, loaded by itself when a file matching `paths:` is touched | the table Rules Read on Demand in `AGENTS.md`; the model reads the file when the work matches |
| `core/rules/reference/` | `.agents/rules/reference/`, `~/.agents/rules/reference/` | `.claude/reference/`, never loaded by itself | the list Reference Documents in `AGENTS.md`, read when the task calls for it |
| `adapters/claude/rules/` | `.claude/rules/` in the project | loaded at launch (`alwaysApply: true`) | not read |

`python3 tools/gen_rules.py` writes `project/.claude/rules/` and `project/.claude/reference/` as byte-for-byte copies, so a Claude Code project install gets the same files as before the move, and writes the table into `core/instructions/project.md.tmpl`, `core/instructions/project.md` and `project/AGENTS.md`, one row per rule with the patterns of its `paths:`. CI runs it with `--check`, so the table and the Claude Code triggers cannot disagree and a rule without a row fails. The installers that write `~/.agents/instructions.md` and a project's `AGENTS.md` copy `core/rules/` beside them; `scripts/init-project.sh` copies it with every profile.

## Skills

Since #1080 the skills have two sources. `core/skills/<name>/` holds the 27 skills whose text names actions, not the tools of one agent: the 11 project skills and 16 global ones (`branch-cleanup`, `ci-fix`, `doc-index`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `issue-work`, `pr-work`, `preflight`, `release`, `research`, `risk-control`, `sonar-fix`, `soup-inventory`, `traceability`). `adapters/claude/skills/<name>/` holds the three that direct Claude Code features (`fleet-orchestrator`, `harness`, `memory-review`), and the Claude Code part of a split shared skill: a directory with the name of a shared skill and no `SKILL.md` (since #1101, `issue-work`, whose team mode and `--auto-restart` are there; since #1102, `pr-work`, which also holds the note on `gh` and the Claude Code sandbox; since #1103, `release`, whose team mode is there). The shared tree is one level deep, because Gemini CLI looks no deeper. The rules of the two trees are in `global/skills/_policy.md`.

| Source | Installed to | Claude Code reads it through | Codex CLI reads it through |
|---|---|---|---|
| `core/skills/<name>/`, global | `~/.agents/skills/<name>/` | a copy at `~/.claude/skills/_internal/<name>/`, as before | `~/.agents/skills/`, read directly |
| `core/skills/<name>/`, project | `.agents/skills/<name>/` in the project | a copy at `.claude/skills/<name>/`, as before | `.agents/skills/`, read directly |
| `adapters/claude/skills/<name>/` | `~/.claude/skills/_internal/<name>/` | read directly | not read |
| `adapters/claude/skills/<name>/` without `SKILL.md`, for a shared `<name>` | added to the Claude Code copy of `<name>` | read with the shared files | not read |

`python3 tools/gen_skills.py` writes the Claude Code copies, `global/skills/_internal/<name>/` and `project/.claude/skills/<name>/`, byte for byte, so a Claude Code install gets the same skill names and paths as before the move and the keyword aliases of `global/CLAUDE.md` keep their path. For a shared skill with `disable-model-invocation: true` it also writes `agents/openai.yaml` with `policy.allow_implicit_invocation: false`, which keeps Codex from starting the skill by itself; that file stays out of the Claude Code copies. It adds the files of the Claude Code part of a split skill to that skill's Claude Code copy only, and rejects such a part that holds a `SKILL.md` or a file with the path of a shared file, so a shared file always reads the same in both copies. The generator rejects a shared skill whose `SKILL.md` body names a Claude Code tool, path, `CLAUDE.md` or `/loop`, and CI runs it with `--check`. The installers that write `~/.agents/instructions.md` and a project's `AGENTS.md` copy the shared skills of that scope beside them; `scripts/init-project.sh` copies the project ones with the full profile.
