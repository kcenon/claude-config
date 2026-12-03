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

> Sub-bullets and examples: see `.agents/rules/reference/coding/anti-patterns.md`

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

> For hook scripts and CI verification, see `.agents/rules/reference/workflow/commit-hooks.md`.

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

## Rules Read on Demand

Some rules apply only to certain files. Before you create or change a file that matches a pattern in the second column, read the rule file in the first column. The paths are relative to `.agents/` in this repository, or to `~/.agents/` when the repository has no `.agents/rules/`.

| Rule file | Files it applies to |
|---|---|
| `rules/api/api-design.md` (API Design) | `**/api/**`, `**/routes/**`, `**/endpoints/**`, `**/controllers/**`, `**/handlers/**`, `**/*.controller.ts`, `**/*.handler.ts`, `**/openapi.*`, `**/swagger.*` |
| `rules/api/architecture.md` (Architecture and Design Principles) | `**/api/**`, `**/routes/**`, `**/endpoints/**`, `**/controllers/**`, `**/handlers/**`, `**/*.controller.ts`, `**/*.handler.ts`, `**/openapi.*`, `**/swagger.*` |
| `rules/api/observability.md` (Observability) | `**/api/**`, `**/routes/**`, `**/endpoints/**`, `**/controllers/**`, `**/handlers/**`, `**/*.controller.ts`, `**/*.handler.ts`, `**/openapi.*`, `**/swagger.*` |
| `rules/api/rest-api.md` (REST API Design Standards) | `**/api/**`, `**/routes/**`, `**/endpoints/**`, `**/controllers/**`, `**/handlers/**`, `**/*.controller.ts`, `**/*.handler.ts`, `**/openapi.*`, `**/swagger.*` |
| `rules/coding/cpp-specifics.md` (C++ Build & Cross-Platform) | `**/*.cpp`, `**/*.cc`, `**/*.h`, `**/*.hpp`, `**/*.c`, `**/*.rs`, `**/*.go`, `**/CMakeLists.txt`, `**/*.cmake` |
| `rules/coding/essentials.md` (Coding Essentials) | `**/*.cpp`, `**/*.cc`, `**/*.h`, `**/*.hpp`, `**/*.py`, `**/*.js`, `**/*.ts`, `**/*.tsx`, `**/*.jsx`, `**/*.java`, `**/*.kt`, `**/*.go`, `**/*.rs`, `**/*.c`, `**/auth/**`, `**/security/**` |
| `rules/compliance/README.md` (Compliance Rules — Per-Standard Index) | `src/safety/**`, `src/medical/**`, `docs/srs/**`, `docs/sdd/**`, `docs/sdp/**`, `tests/safety/**`, `risk-file/**`, `problem-reports/**` |
| `rules/compliance/iec-62304.md` (IEC 62304 — Medical Device Software Lifecycle) | `src/safety/**`, `src/medical/**`, `docs/srs/**`, `docs/sdd/**`, `docs/sdp/**`, `tests/safety/**`, `tests/integration/**`, `risk-file/**`, `problem-reports/**`, `configuration/**` |
| `rules/compliance/iso-13485.md` (ISO 13485 — Quality Management System for Medical Devices) | `docs/qms/**`, `docs/sdp/**`, `docs/srs/**`, `docs/sdd/**`, `docs/test-reports/**`, `configuration/**`, `tools/**`, `tests/validation/**`, `design-history-file/**`, `device-master-record/**` |
| `rules/compliance/iso-14971.md` (ISO 14971 — Risk Management for Medical Devices) | `risk-file/**`, `docs/risk-management/**`, `docs/srs/**`, `docs/sdd/**`, `tests/safety/**`, `post-market/**`, `labelling/**`, `user-instructions/**` |
| `rules/operations/ops.md` (Operations: Cleanup & Monitoring) | `**/scripts/**`, `Makefile`, `**/CMakeLists.txt`, `**/monitoring/**`, `**/metrics/**`, `**/observability/**`, `**/*.prometheus.*`, `**/*.grafana.*` |
| `rules/project-management/build.md` (Build and Dependency Management) | `**/CMakeLists.txt`, `**/*.cmake`, `**/Makefile`, `**/makefile`, `**/*.mk`, `**/BUILD`, `**/BUILD.bazel`, `**/WORKSPACE`, `**/WORKSPACE.bazel`, `**/build.gradle`, `**/build.gradle.kts`, `**/settings.gradle`, `**/settings.gradle.kts`, `**/gradle.properties`, `**/pom.xml`, `**/package.json`, `**/package-lock.json`, `**/npm-shrinkwrap.json`, `**/yarn.lock`, `**/pnpm-lock.yaml`, `**/go.mod`, `**/go.sum`, `**/Cargo.toml`, `**/Cargo.lock`, `**/pyproject.toml`, `**/requirements*.txt`, `**/Pipfile`, `**/Pipfile.lock`, `**/poetry.lock`, `**/Gemfile`, `**/Gemfile.lock`, `**/composer.json`, `**/composer.lock`, `**/Dockerfile`, `**/docker-compose*.yml`, `**/docker-compose*.yaml`, `**/*.csproj`, `**/*.fsproj`, `**/*.vbproj`, `**/*.sln` |
| `rules/project-management/documentation.md` (Documentation Standards) | `**/docs/**`, `**/README*`, `**/CHANGELOG*` |
| `rules/project-management/testing.md` (Testing Strategy) | `**/*.test.ts`, `**/*.test.tsx`, `**/*.test.js`, `**/*.spec.ts`, `**/*.spec.js`, `**/test_*.py`, `**/*_test.py`, `**/*_test.go`, `**/tests/**`, `**/test/**`, `**/__tests__/**` |
| `rules/tools/gh-cli-scripts.md` (GitHub CLI Scripts) | `scripts/gh/**` |
| `rules/workflow/build-verification.md` (Build Verification Workflow) | `**/CMakeLists.txt`, `**/*.cmake`, `**/Makefile`, `**/makefile`, `**/package.json`, `**/build.gradle*`, `**/settings.gradle*`, `**/pom.xml`, `**/Cargo.toml`, `**/pyproject.toml`, `**/go.mod`, `**/*.csproj`, `**/*.sln` |
| `rules/workflow/ci-resilience.md` (CI Resilience Patterns) | `**/.github/workflows/*.yml`, `**/.github/workflows/*.yaml`, `**/Makefile`, `**/CMakeLists.txt`, `**/go.mod`, `**/Cargo.toml`, `**/package.json` |
| `rules/workflow/git-conflict-resolution.md` (Git Conflict Resolution) | `**/*.orig`, `**/*.rej`, `**/*.lock`, `**/package-lock.json`, `**/go.sum` |
| `rules/workflow/github-issue-5w1h.md` (GitHub Issue Guidelines (5W1H Principle)) | `.github/**`, `**/ISSUE_TEMPLATE/**` |
| `rules/workflow/github-pr-5w1h.md` (GitHub Pull Request Guidelines (5W1H Principle)) | `.github/**`, `**/PULL_REQUEST_TEMPLATE*` |
| `rules/workflow/performance-analysis.md` (Performance Analysis Procedure) | `**/benchmark/**`, `**/benchmarks/**`, `**/perf/**`, `**/profiling/**`, `**/*bench*.cpp`, `**/*bench*.py` |

## Reference Documents

Stored in `rules/reference/` beside the rules (`api/`, `coding/`, `project-management/`, `workflow/`,
and `security-examples.md` at its root). Nothing loads them by default; read one by its path when the task calls for it:
- `anti-patterns` -- Before/after examples for core principles
- `5w1h-examples` -- Issue/PR templates with full 5W1H
- `agent-teams` -- Multi-agent patterns and configuration
- `commit-hooks` -- Git hook scripts and CI verification
- `session-resume-templates` -- Resume file format templates
- `command-construction` -- Keeping Bash/PowerShell calls matchable against allow rules
- `automation-patterns` -- GitHub Actions patterns
- `issue-examples` -- Issue splitting and examples
- `label-definitions` -- GitHub label taxonomy
- `api-design-examples`, `architecture-examples`, `observability-examples` -- Worked samples for the `api/` rules
- `performance-examples`, `error-handling-examples`, `safety-examples` -- Worked samples for the `coding/` rules
- `documentation-templates`, `build-examples`, `testing-examples` -- Templates and samples for the `project-management/` rules
- `security-examples` -- Worked samples for `security.md`
