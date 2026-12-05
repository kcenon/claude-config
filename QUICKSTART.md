# Quick Start Guide

A 3-minute guide to deploy the common_harness coding-agent settings (Claude Code, Codex) to another system.

---

## Contents

```
claude_config_backup/
├── core/            # Tool-neutral sources (instructions, rules, skills, agents, guards)
├── adapters/        # Per-tool parts (claude/, codex/)
├── enterprise/      # Enterprise settings (system-wide)
├── global/          # Global CLAUDE settings (~/.claude/)
├── project/         # Project CLAUDE settings
├── plugin/          # Claude Code Plugin (Beta)
├── plugin-lite/     # Lightweight Plugin (Guardrails Only)
├── scripts/         # Automation scripts
├── docs/            # Design docs and guides
├── README.md        # Detailed guide
└── QUICKSTART.md    # This file
```

---

## 3-Minute Installation

### Step 1: Copy (30 seconds)

**macOS/Linux:**
```bash
# Copy via USB, cloud, or network
cp -r claude_config_backup ~/

# Or
git clone https://github.com/kcenon/common_harness.git ~/claude_config_backup
```

**Windows (PowerShell):**
```powershell
git clone https://github.com/kcenon/common_harness.git ~\claude_config_backup
```

### Step 2: Install (1 minute)

**macOS/Linux:**
```bash
cd ~/claude_config_backup
./scripts/install.sh
```

**Windows (PowerShell 7+):**
```powershell
cd ~\claude_config_backup
.\scripts\install.ps1
```

**Windows one-line alternative:**
```powershell
irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex

# Unattended defaults
$env:FORCE_MODE = '1'; irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex
```

> **Note**: If the `claude` CLI is missing, the installer offers (with consent) to run Anthropic's native installer (`https://claude.ai/install.{sh,ps1}`). Decline to install manually later. See [PREREQUISITES.md → Auto-installed by bootstrap](PREREQUISITES.md#auto-installed-by-bootstrap).

**Clone installer selection (`scripts/install.*`):**
```
Select installation type:
  1) Global settings only (~/.claude/)
  2) Project settings only (current directory)
  3) Both (recommended)
  4) Enterprise settings only (admin required)
  5) All (Enterprise + Global + Project)

Selection (1-5) [default: 3]: 3
```

**Bootstrap one-line selection (`bootstrap.*`):**
```
Select installation type:
  1) Global settings only (~/.claude/)
  2) Project settings only (current directory)
  3) Both (recommended)
  4) Clone repository only (manual install)

Selection (1-4) [default: 1]: 1
```

**Guard ask mode (optional, off by default):** `./scripts/install.sh --guard-ask-mode resolve` (or `INSTALL_GUARD_ASK_MODE=resolve`; `auto` also turns on auto mode) lets the model resolve a confirmation the guard can explain, such as a `git reset --hard` on a dirty tree, instead of asking you. It removes your review of those commands; read [HOOKS.md: Guard ask mode](HOOKS.md#guard-ask-mode) first. `--guard-ask-mode ask` turns it off.

**Choosing the tools:** `./scripts/install.sh --tools claude,codex` (Windows: `.\scripts\install.ps1 -Tools claude,codex`) installs the shared tree in `~/.agents/` once and an adapter for each tool: Claude Code in `~/.claude/`, Codex CLI in `~/.codex/`. Without `--tools` the installer takes the tools it finds (the `claude` or `codex` command on `PATH`, or an earlier install), so a machine with Codex CLI gets the Codex adapter too; `--tools claude` keeps a Claude Code-only install. `--tools codex` leaves `~/.claude` alone. `./scripts/install.sh --uninstall codex` removes one tool and keeps `~/.agents/` and the other tool. For Codex, trust the hook once in Codex's `/hooks`, or the guards do not run. See [docs/guides/CODEX.md](docs/guides/CODEX.md) and [docs/install.md](docs/install.md#tool-selection).

### Step 3: Verify Git Identity (30 seconds)

Installers auto-fill `~/.claude/git-identity.md` from `git config --global user.name` and `git config --global user.email` when both values exist. Check the installed values:

**macOS/Linux:**
```bash
grep -E "^(name|email):" ~/.claude/git-identity.md
```

**Windows:**
```powershell
Get-Content $HOME\.claude\git-identity.md | Select-String '^(name|email):'
```

If the file still contains placeholders, edit it:

**macOS/Linux:**
```bash
vi ~/.claude/git-identity.md
```

**Windows:**
```powershell
notepad $HOME\.claude\git-identity.md
```

**Placeholder example:**
```yaml
name: "Your Name"      # <- Change this
email: "you@email.com" # <- Change this
```

### Step 4: Restart (30 seconds)

```bash
# Quit and restart Claude Code
# Or open a new terminal
```

---

## Verification

```bash
# Check settings
cat ~/.claude/CLAUDE.md

# Verify files exist
ls ~/.claude/
```

### Files an install writes

| Install type | Files |
|---|---|
| Global | `~/.agents/instructions.md` (the rules every coding agent reads), `~/.agents/rules/` (rules read on demand), and under `~/.claude/`: `CLAUDE.md`, which imports it, `commit-settings.md`, `conversation-language.md`, `settings.json`, `hooks/`, `skills/` |
| Project | `AGENTS.md` (the project rules every coding agent reads), `.agents/rules/` (the rules its table names), `CLAUDE.md`, which imports it with `@AGENTS.md`, `.claude/rules/`, `.claude/reference/`, `.claude/settings.json` |
| `--tools` naming `codex` | `~/.agents/` as above, `~/.codex/AGENTS.md`, a copy of `~/.agents/instructions.md`, the guards under `~/.codex/hooks/`, the agent roles under `~/.codex/agents/`, the command rules `~/.codex/rules/default.rules`, and a `config.toml` template (written only where none exists; otherwise beside it as `config.toml.claude-config`) |

A project that already has its own `CLAUDE.md` keeps it. Add the line `@AGENTS.md` to it, or Claude Code does not read the shared project rules; the installer prints this line when it is missing.

---

## Daily Usage

### Backup (after settings change)

```bash
cd ~/claude_config_backup
./scripts/backup.sh
# Type: 3 (Both)
```

### Sync (between multiple systems)

```bash
cd ~/claude_config_backup
git pull
./scripts/sync.sh
# Direction: 3 (Compare only) -> 1 or 2 (Sync)
```

---

## Troubleshooting

### Scripts won't run

**macOS/Linux:**
```bash
chmod +x scripts/*.sh
```

**Windows (Execution Policy):**
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

### File not found

```bash
# Check path
ls -la ~/.claude/
ls -la ~/claude_config_backup/
```

### Worried about overwriting

```bash
# Check differences first
./scripts/sync.sh
# Select: 3 (Compare only)
```

---

## Learn More

See `README.md` for detailed information:
- Advanced usage
- Scenario-based guides
- FAQ

---

## What's Next

### Try a skill

> **Two invocation modes.** `/git-status`, `/code-quality`, `/security-audit`, `/performance-review`, `/pr-review` are slash-catalog skills — Claude Code's `/`-autocomplete will suggest them. The workflow-automation set (`issue-work`, `pr-work`, `release`, `issue-create`, `branch-cleanup`, `harness`, `doc-index`, `doc-review`, `implement-all-levels`) is intentionally hidden under `~/.claude/skills/_internal/` and resolved by the **Skill Aliases** keyword list in `global/CLAUDE.md`. Type the keyword as the leading command — the leading `/` is optional, but `/`-autocomplete will not suggest these. See [Features → Skills](docs/guides/FEATURES.md#skills--what-you-can-do).

````bash
# Slash-catalog skills (autocompleted)
/git-status                              # Check repo status
/code-quality src/                       # Review code quality

# Keyword-aliased skills (no autocomplete; the Skill Aliases list resolves them)
issue-create my-project --type feature   # leading slash optional
issue-work my-project 42                 # automate an issue from start to PR
````

### Choose your path

| I want to... | Go to |
|--------------|-------|
| Understand what I just installed | [What You Get](README.md#what-you-get) |
| See all available skills | [Skills](docs/guides/FEATURES.md#skills--what-you-can-do) |
| Customize hooks and settings | [HOOKS.md](HOOKS.md) |
| Set up for my team | [Enterprise Settings](docs/guides/INSTALLATION.md#enterprise-settings) |
| Understand token optimization | [Token Optimization](docs/guides/FEATURES.md#token-optimization) |
| Design multi-agent teams | Run `/harness` in Claude Code |

---

**Installation complete! Now enjoy Claude Code!**
