# Universal Development Guidelines

Conventions for this repository. Works with `~/.claude/CLAUDE.md` (global). The rules every coding agent follows are in `AGENTS.md`, imported here; this file adds what only Claude Code reads.

@AGENTS.md

- Rules use YAML frontmatter for automatic loading.
- The rules in the table Rules Read on Demand of `AGENTS.md` are also in `.claude/rules/`, which Claude Code loads by their `paths:` when a matching file is touched; a rule it has loaded need not be read again from `.agents/rules/`.

## Reference Docs

- The list is under Reference Documents in `AGENTS.md`. Claude Code has the same files in `.claude/reference/`, outside the auto-loaded `.claude/rules/` tree, so they are never injected by default.

## Skills

> Presence is not availability: `skillOverrides` in `.claude/settings.local.json`
> disables individual skills, and a disabled skill fails silently. That file is
> machine-local -- no installer creates it, `.gitignore` excludes it -- so a
> directory listing of `.claude/skills/` does not tell you which skills are
> active. Absent the key, as in the shipped template, all are enabled.

## MCP

Use `.mcp.json` at project root for team-shared MCP server definitions (committed to Git).
Transport examples: `project/.mcp.json.example` in the common_harness repository (not installed; `scripts/init-project.sh --profile full` copies it to the project root). Never hardcode secrets -- use `${VAR}` in `.env`.
