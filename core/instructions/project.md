# Project Instructions

Rules that apply in every session in this repository, whatever the coding agent. Defer to language-specific conventions (PEP 8, C++ Core Guidelines, etc.).

## Core Principles

1. **Think Before Acting** — State assumptions explicitly. If uncertain, ask.
2. **Minimize & Focus** — Minimum code that solves the problem. Nothing speculative.
3. **Surgical Precision** — Touch only what you must. Clean up only your own mess.
4. **Verify & Iterate** — Define success criteria. Loop until verified.

Self-check: "Would a senior engineer say this diff is focused, minimal, and well-verified?"

### Behavioral Guardrails

- Stay focused on the user's original request. Note unrelated issues at the end without acting on them.
- If the same approach fails 3 times, stop and propose alternatives rather than retrying blindly.
- **Bias toward execution** — When asked to update or edit documents, start making changes immediately. Do not spend the entire session analyzing and planning. Apply changes incrementally and show progress. Only create a brief plan (max 5 bullet points) before starting execution.

> Sub-bullets and examples: see `.claude/reference/coding/anti-patterns.md`

## Work Environment

- **Timezone**: Asia/Seoul (KST/UTC+9). Convert relative dates to absolute.
- **Locale**: Uijeongbu-si, Gyeonggi-do, Republic of Korea. Use Korean holidays/business hours when relevant.
- **Knowledge cutoff**: Verify via web search when information may be newer than cutoff. Cite sources.

### Platform Notes

- PowerShell scripts with non-ASCII characters (Korean, CJK): use UTF-8 with BOM encoding.
- When converting between document formats, prefer Mermaid for diagram representation over ASCII art or SVG generation.

## Code and Documentation Language

Prose (comments, documentation, PR/issue bodies, commit descriptions) uses **English**.
Code identifiers (variables, functions, classes, files) always use **English** due to language syntax requirements.

### Scope

- Variable/function/class/file names → English (language syntax requirement)
- Comments, error messages, log messages → English
- README, API docs, architecture docs, PR descriptions, issue templates → English
- Commit messages → English (see Git Commit Message Format below)

### Special Cases

- Korean company names in code: romanize (e.g., `class SamsungAPI`)
- Localization files: keep original strings
- Korean project override: create `CLAUDE_KO.md` in project root

## Git Commit Message Format

Use **Conventional Commits**: `type(scope): description`

### Types

feat, fix, docs, style, refactor, perf, test, build, ci, chore, security

### Rules

- **Scope**: Optional but recommended, lowercase (e.g., `auth`, `network`, `ui`)
- **Description**: English, imperative mood, no period, ≤50 chars
- **Description first char**: lowercase ASCII by default; Hangul also accepted under `CLAUDE_CONTENT_LANGUAGE=korean_plus_english`
- **Body**: Optional. Explain what/why, wrap at 72 chars, blank line after description
- **Footer**: `BREAKING CHANGE: ...` or `Closes #123`

### Attribution Policy

No AI/Claude attribution or emojis in commit messages. See the global instructions (Commit, Issue, and PR Settings).

> For hook scripts and CI verification, see `.claude/reference/workflow/commit-hooks.md`.

## Branching Strategy

### Branch Model

| Branch | Purpose | Protection |
|--------|---------|------------|
| `main` | Production releases only | PR required, CI must pass |
| `develop` | Integration branch (default) | PR required |
| `feature/*`, `fix/*`, `chore/*` | Work branches | None |

### Workflow

1. Create work branch from `develop`
2. Squash merge to `develop` via PR
3. Delete work branch after merge
4. Release: squash merge `develop` → `main` via PR (CI gate)
5. After release merge: delete `develop`, recreate from `main`

### CI Policy

CI scope is decided by each workflow's `pull_request` trigger, not by the branch
model. A `pull_request:` trigger with **no `branches:` filter fires on PRs to every
base branch, `develop` included** — so unless a workflow explicitly filters to
`main`, feature PRs to `develop` run it too.

Verify before assuming either way: grep the `branches:` filters under
`.github/workflows/` rather than relying on this document. Budget accordingly —
a feature PR to `develop` usually costs a full CI run, not zero.

The "CI gate" invariant (a task is not complete while any `gh pr checks` entry is
failing, pending, or incomplete) therefore applies to `develop` PRs as well.

### Enforcement Layers

| Layer | Mechanism | Scope |
|-------|-----------|-------|
| Pre-push hook | `hooks/pre-push` | Blocks direct push to `main`/`develop` |
| PreToolUse hook | `dangerous-command-guard` | Denies a Claude-driven `git push` to `main`/`master`/`develop` |
| GitHub Actions | `validate-pr-target.yml` | Auto-closes non-develop PRs targeting `main` |
| Release skill | integrity check | Warns if `main` diverged from `develop` before release |
