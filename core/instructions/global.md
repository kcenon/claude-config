# Global Instructions

Rules that apply in every session, whatever the coding agent.

## Always-on Invariants

- 3-fail rule: stop and propose alternatives after 3 identical failures
- CI gate: task is NOT complete while any `gh pr checks` entry is failing, pending, or incomplete
- Protected branches: never direct-push to `main` or `develop`; PR + squash merge only
- Conflicts: never auto-resolve source code; `git merge --abort` if intractable
- Command length: keep each Bash/PowerShell call short enough to parse (target <~900 bytes); extract longer logic to a `.ps1`/`.sh` file and invoke by path

## Commit, Issue, and PR Settings

No AI/Claude attribution in commits, issues, or PRs.
Enforced for commit messages by the `commit-msg` git hook installed by `hooks/install-hooks.sh`. No hook checks PR, issue or release text: follow this rule there as an instruction.

Filename references to project root config files (`CLAUDE.md`, `CLAUDE.local.md`) and narrative mentions of the config (e.g. "the CLAUDE config loader") are allowed in commit subjects — only attribution patterns (`Co-Authored-By:` trailers, bot emoji adjacent to Claude/Anthropic, "generated/created/authored {with|by|using} {Claude|Anthropic}" prose) are rejected. See the three-pattern design comment in `hooks/lib/validate-commit-message.sh` for the exact rules.

All GitHub Issues and Pull Requests must follow the active `CLAUDE_CONTENT_LANGUAGE` policy (English by default). The rules are defined in `hooks/lib/validate-language.sh` (single source of truth — see issue #410 for the design and #447 for the `exclusive_bilingual` mode):

| `CLAUDE_CONTENT_LANGUAGE` | Per-artifact rule |
|---------------------------|-------------------|
| `english` (default, unset, or empty) | ASCII only. Allowlisted English typographic punctuation accepted: em-dash, en-dash, curly quotes, ellipsis, NBSP. |
| `korean_plus_english`     | ASCII + Hangul (Syllables / Jamo / Compat Jamo). Mixed inline allowed. |
| `exclusive_bilingual`     | Each artifact (title / body / comment) is **either** English-only **or** Korean-only — no inline mixing. Inside Korean artifacts, the following ASCII containers are allowed: fenced code blocks, inline code, URLs, and the `한국어(English)` translation form. |
| `any`                     | Skip language validation. |

Sub-agents and skills MUST resolve the runtime policy from `CLAUDE_CONTENT_LANGUAGE` rather than hard-coding "English only". When in doubt, defer to this file and the dispatcher in `validate-language.sh`.
