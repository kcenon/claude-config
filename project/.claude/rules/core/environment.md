---
alwaysApply: true
---

# Work Environment (Claude Code)

The timezone, locale and platform rules are in `AGENTS.md`, which `CLAUDE.md` imports.

## Command Construction (Bash / PowerShell)

Keep each Bash or PowerShell call under ~900 bytes and to a single subcommand, so
it can match `permissions.allow`; extract longer logic to a `.sh`/`.ps1` file and
invoke it by path. PowerShell pitfalls and prompt-free rewrites:
`@load: reference/command-construction`.
