# Global Command Policies

## Where a Skill Lives

Skills are written in the common_harness repository, in one of two source trees (#1080):

| Source | Holds | Installed to |
|---|---|---|
| `core/skills/<name>/` | A skill every coding agent can use | `~/.agents/skills/<name>/` (global) or `.agents/skills/<name>/` (project), read by Codex; Claude Code gets a copy, see below |
| `adapters/claude/skills/<name>/` | A skill that directs Claude Code features: subagents and their messages, task and team tools, hooks, memory, `settings.json` | `~/.claude/skills/_internal/<name>/` only |

- **One level deep.** A shared skill is `core/skills/<name>/SKILL.md`, never in a group directory or inside another skill. Gemini CLI looks for `SKILL.md` and `*/SKILL.md` only, so the `_internal/<name>/` nesting is not used in the shared tree. `scripts/validate_skills.sh` and `tools/gen_skills.py` reject a deeper skill.
- **Neutral wording.** The body of a shared `SKILL.md` names an action, not a tool: "delegate each partition to a subagent", not a tool call; "ask the user to choose", not a question tool; "the tool's instruction file", not `CLAUDE.md`; a sibling skill by name and by its relative path (`../ci-fix/SKILL.md`), not by a `~/.claude` path. `tools/gen_skills.py` rejects a shared body that names a Claude Code tool (`Agent(`, `SendMessage`, `AskUserQuestion`, `TodoWrite`, the task and team tools, `subagent_type`, `run_in_background`), a `.claude/` or `~/.claude/` path, `CLAUDE.md`, or `/loop`. The frontmatter is not checked: each tool ignores a key it does not know, so Claude-only keys such as `allowed-tools` stay. Files under `reference/` and `scripts/` are not checked.
- **Claude-only skills.** A skill whose steps only make sense with Claude Code features goes to `adapters/claude/skills/`. What #1084 decided for each of the seven that were there after #1080, and why, is in the decision table of `docs/design/tool-neutral-layout.md` (Claude-Bound Skills).
- **When a skill may stay tool-specific.** A skill stays in `adapters/claude/skills/` only when all of these hold, and the reason is recorded in that decision table:
  1. A step the skill cannot drop needs a feature whose Codex equivalent is "no" or "not verified" in the feature table of the same section. A feature that no fact, run or document in the repository covers counts as missing.
  2. Without that feature the workflow is no longer the skill's workflow: no fallback (asking in the conversation, a foreground wait, an `--inline` mode) keeps it usable.
  3. Rewording would not remove the dependency: the feature is the skill's mechanism (background workers for `fleet-orchestrator`), or the skill's output or data belongs to Claude Code (agent files for `harness`, memory for `memory-review`).
- **Split, not kept.** When only an optional mode needs such a feature (a team mode, a session restart), the workflow goes to `core/skills/` and the mode stays in a short Claude Code part. When none is needed, the skill is reworded and moved.
- **Where the Claude Code part lives.** The Claude Code part of a split skill is `adapters/claude/skills/<name>/` with the name of the shared skill and no `SKILL.md` (an overlay, #1101). Its files, usually `reference/` files, are added to the Claude Code copy of `<name>` and to no other copy. A shared file may not be replaced: `tools/gen_skills.py` rejects an overlay that holds a `SKILL.md` or a file with the path of a file of the shared skill. The shared `SKILL.md` names the part by its relative path and says what happens where it is absent, for example "team mode is in `reference/team-mode.md`; without that file, run solo mode". `issue-work`, `pr-work` and `release` are split this way.
- **Revisit.** A decision that rests on "not verified" is revisited when a recorded run (for example in `tests/cross-tool/`) shows the feature on the other tool.
- **Generated copies.** `python3 tools/gen_skills.py` writes the Claude Code copies, which the installers put where Claude Code reads them, as before: the global skills of `core/skills/` with their Claude Code parts and all of `adapters/claude/skills/` to `global/skills/_internal/`, the project skills (`PROJECT_SKILLS` in the generator) to `project/.claude/skills/`. Edit the source, never a copy; CI runs the generator with `--check`.
- **Invocation on Codex.** For a shared skill with `disable-model-invocation: true` the generator writes `agents/openai.yaml` beside it with `policy.allow_implicit_invocation: false`, the Codex setting with the same effect: Codex runs the skill only when it is named. The file stays out of the Claude Code copies.

## Atomic Multi-Phase Execution

When a user specifies multiple phases — "Phase 1/2/3", "up to Phase N", "until all are created", or similar multi-step directives — treat the full plan as a single atomic unit.

- Complete ALL phases before returning control to the user
- Do NOT pause between phases for mid-plan confirmation
- Do NOT ask "shall I continue?" between phases — the user already said yes by specifying the plan
- Only stop early if a real blocker is encountered: missing file, auth error, destructive-action confirmation, or genuinely ambiguous requirement. State the blocker explicitly and wait for resolution
- Progress updates between phases are fine; confirmation prompts are not

This rule exists because long multi-phase requests otherwise incur repeated "continue" prompts as the model pauses mid-plan for phantom confirmation. The user's original plan specification is the only confirmation needed.

## Common Rules

- Git/GitHub output (commits, PRs, issues, release notes): English
- No emojis in commits, PR titles, issue titles
- Commit format: Conventional Commits (`type(scope): description`)
- Use closing keywords (`Closes #N`) in PR descriptions when applicable
- All builds must pass before PR; all CI checks must pass before merge. Verify with `gh pr checks` — never merge when any check shows fail, pending, cancelled, or timed_out. Never rationalize failures as "unrelated" or "pre-existing"
- See `rules/workflow/build-verification.md` for verification patterns
- Batch processing: 2-second pause between items, 0.3-second pause between API calls during discovery
- Batch mode: max 200 repos for cross-repo discovery, max 100 items per repo
- Batch failure: continue to next item on failure, present summary at end

## Iteration Control Schema

Skills that perform iterative work (retry loops, polling loops, multi-round refinement) declare halting semantics in their frontmatter. This elevates the prose rule "if the same approach fails 3 times, stop and propose alternatives" (`global/CLAUDE.md`) to machine-readable, per-skill metadata.

```yaml
max_iterations: <int>          # Hard upper bound on loop iterations
halt_condition: "<expression>" # Legacy: natural language or regex describing success/abort signal
halt_conditions:               # Preferred: structured form (array of {type, expr}); string form also accepted in P1 grace period
  - { type: success, expr: "<expression>" }
  - { type: limit,   expr: "<expression>" }
on_halt: "<action>"            # What to do when a halt condition fires (report, escalate, exit)
```

Note: these fields (`max_iterations`, `halt_condition`, `halt_conditions`, `on_halt`, and the `loop_safe` flag below) are LLM-advisory metadata only — Claude Code does not enforce them at runtime. The harness surfaces the `SKILL.md` frontmatter into the model's context, and the model self-regulates against the declared limits as a prompt-level discipline. For deterministic enforcement (hard counters, kill switches, budget caps), use a `PreToolUse` hook with persistent counter state or environment-variable limits read by the skill body.

Required for skills whose body contains a polling loop, retry loop, or multi-round iteration (`issue-work`, `pr-work`, `ci-fix`, `release`, `research`, `fleet-orchestrator`). Optional otherwise.

Prefer regex or symbolic halt conditions over free-form prose when the signal is deterministic (CI status, exit codes). Reserve natural language for cases where interpretation is intrinsically subjective.

`halt_condition` (singular, string) is the legacy key. `halt_conditions` (plural) is the structured replacement: array entries are `{type, expr}` where `type ∈ [success, failure, limit, user, fallback]`. Both keys validate during the P1 grace period; A2/A3 will migrate skills and tighten enforcement.

## Loop-Safety Flag

Every skill declares whether repeated invocation is idempotent — i.e., wrapping it in the harness `/loop` skill would not duplicate external artifacts, spam services, or corrupt state.

```yaml
loop_safe: true | false
```

- `loop_safe: true` — invocations are idempotent, read-only, or self-deduplicating. Safe to wrap in `/loop`. Examples: `research`, `ci-fix` (retry is the mechanism), `doc-index`, `doc-review`, `preflight`.
- `loop_safe: false` — invocations create external artifacts (PRs, issues, releases, branch deletions) or mutate shared state. Wrapping in `/loop` would produce duplicates or destructive cascades. Examples: `issue-work`, `pr-work`, `release`, `branch-cleanup`, `issue-create`, `harness`, `implement-all-levels`, `fleet-orchestrator`.

Rules and anti-patterns: `docs/loop-patterns.md`.

## Workspace Layout

Skills that produce per-invocation artifacts write them to a workspace directory using a numeric phase prefix so the filesystem reflects pipeline order:

```
_workspace/{date}-{n}/NN_<phase>.<ext>
```

- `{date}` — invocation date in `YYYY-MM-DD` form.
- `{n}` — 1-based ordinal for invocations in the same day.
- `NN_` — 2-digit zero-padded phase index (`00_`, `01_`, …, `99_`). The leading zero keeps lexical order aligned with execution order.
- `<phase>` — lowercase snake_case phase name (e.g. `discovery`, `plan`, `implement`, `review`).
- `<ext>` — artifact extension (`md`, `json`, `txt`, `log`, …).

Examples:

```
_workspace/2026-04-26-1/00_discovery.md
_workspace/2026-04-26-1/01_plan.md
_workspace/2026-04-26-1/02_implement.log
_workspace/2026-04-26-1/03_review.md
```

The last `NN_*.ext` file in a workspace is the immediate halt-trace anchor: combined with `halt_conditions` (P1), it pinpoints where iteration stopped and why. Existing artifacts are point-forward only — no migration is required for prior workspaces.

`scripts/check_workspace_prefix.sh` enforces the convention: non-conforming files emit warnings (not failures) during the rollout.

## Severity

Code-review domain skills declare severity in their frontmatter so triage can be automated. Free-form prose previously produced inconsistent merge-block thresholds; the enum collapses that ambiguity.

```yaml
severity: S1 | S2 | S3              # Primary tier this skill triages at
finding_levels: [S1, S2, S3]        # Subset of levels this skill emits findings at
```

| Tier | Meaning | Effect on PR |
|------|---------|--------------|
| `S1` | Block-merge | Reviewer must resolve before merge — no exceptions |
| `S2` | Review-required | Reviewer attention requested; can be acknowledged-and-deferred |
| `S3` | Advisory | Informational only; no action required |

Both fields are optional and apply to code-review domain skills only (e.g. `code-quality`, `security-audit`, `pr-review`). `doc-review` and `release` are explicitly out of scope — they describe gates, not findings, and would create category errors.

`finding_levels` lists every level the skill may surface. A skill with `severity: S2` and `finding_levels: [S1, S2]` triages at S2 by default but can escalate individual findings to S1.

## Tier Preset Schema

Skills whose `SKILL.md` body exceeds 5 KB declare tier presets in their frontmatter so callers can load the skill at a depth that matches the task. The schema exposes three tiers — `light`, `standard`, `deep` — each mapping to a list of reference documents and optional flags that shape runtime behavior.

```yaml
tiers:
  light:
    ref_docs: []              # Minimal context; load only SKILL.md body
    deep_checks: false        # Skip expensive validation passes
    max_files: <int>          # Optional cap on files fetched/inspected
  standard:
    ref_docs: [core]          # Baseline reference set for typical invocations
    deep_checks: false
    max_files: <int>
  deep:
    ref_docs: [core, advanced] # Full reference set for thorough workflows
    deep_checks: true          # Enable exhaustive checks
    max_files: <int>
default_tier: standard        # Tier used when caller omits --tier
```

- `ref_docs` — keys referencing `reference/*.md` files already shipped with the skill. Keys are skill-defined aliases (`core`, `advanced`, `batch`, `team`, etc.) resolved against the skill's own `reference/` directory.
- `deep_checks` — opt-in flag for deeper verification passes (extra lint, full build, integrity checks). Skills that do not distinguish cheap vs expensive passes may omit this field.
- `max_files` — advisory cap on the number of files the skill should enumerate or modify in a single invocation. Omit when the skill is naturally scoped.
- `default_tier` — the tier applied when the caller does not pass `--tier`. Defaults to `standard` unless the skill documents otherwise.

### When to Apply

Recommended for skills whose `SKILL.md` body exceeds 5 KB; adopted incrementally rather than all at once (current tiered skills: `issue-work`, `pr-work`, `fleet-orchestrator`, `harness`, `release` — see the phased-rollout note under "Tiered Skills" in `docs/TOKEN_OPTIMIZATION.md`). Optional for smaller skills, where a single loading mode suffices.

### Invocation

Callers select a tier with a command-line flag passthrough:

```
/<skill> --tier=light|standard|deep [other args]
```

When `--tier` is omitted, the skill runs at its declared `default_tier`. Unknown tier values fall back to `default_tier` with a warning.

### Cross-reference

See `docs/TOKEN_OPTIMIZATION.md` for token-impact figures and empirical guidance on when each tier is appropriate.

## Safety-Class Metadata

Skills declare their applicability to safety-classified projects via frontmatter so consumers on the regulated-industry track can filter activities by the SW Safety Class of the calling project. The fields are metadata-only -- declaring a class does not change skill behavior; it exposes the contract that future filtering layers (e.g. `evidence-pack`'s manifest) can read.

```yaml
iso_class: A | B | C | none
safety_class:                        # Optional, multi-domain map
  iec_62304: A | B | C
  iso_26262: QM | ASIL-A | ASIL-B | ASIL-C | ASIL-D
  iec_61508: SIL-1 | SIL-2 | SIL-3 | SIL-4
  do_178c:   A | B | C | D | E
applies_at_or_above: A | B | C       # Optional, minimum class for participation
```

### `iso_class` (required)

Every `SKILL.md` must declare `iso_class`. The value is the IEC 62304 §5.3 SW Safety Classification the skill applies to.

| Value | Meaning |
|-------|---------|
| `A`   | Skill applies at every safety class (Class A and above). Safety-relevant skills (`traceability`, `evidence-pack`, `risk-control`) and any skill whose body explicitly references compliance, traceability, or evidence collection use this value. |
| `B`   | Skill applies at Class B and above. Reserved for skills that introduce rigor only meaningful when the project handles non-serious-injury risk. |
| `C`   | Skill applies at Class C only. Reserved for skills tied to life-supporting / life-sustaining device development. |
| `none`| Default. Skill is not safety-relevant; it neither requires nor produces evidence the regulated-industry track depends on. Use this for general workflow skills (`git-status`, `documentation`, `pr-review`, etc.). |

### `safety_class` (optional, multi-domain)

When a skill needs to express applicability across more than the IEC 62304 axis, it adds a `safety_class:` map. The map's keys are domain identifiers; the values are domain-native enums. The keys are mutually independent -- a skill may set any subset.

| Key | Domain | Values |
|-----|--------|--------|
| `iec_62304` | Medical-device software (IEC 62304:2006 + Amd 1:2015) | `A`, `B`, `C` |
| `iso_26262` | Automotive functional safety (ISO 26262) | `QM`, `ASIL-A`, `ASIL-B`, `ASIL-C`, `ASIL-D` |
| `iec_61508` | General functional safety (IEC 61508) | `SIL-1`, `SIL-2`, `SIL-3`, `SIL-4` |
| `do_178c`   | Airborne software (RTCA DO-178C) | `A`, `B`, `C`, `D`, `E` |

`safety_class.iec_62304` is informational; the canonical IEC 62304 declaration is `iso_class`. The two are kept consistent by convention -- if `iso_class: A` then `safety_class.iec_62304: A` (when present).

### `applies_at_or_above` (optional)

Names the minimum class at or above which the skill participates in regulated workflows. Consumers filter the active skill set by comparing the calling project's declared class against this field. Example: `applies_at_or_above: A` means the skill participates whenever the project is Class A, B, or C.

### When to Apply

Required for every `SKILL.md` (default `iso_class: none`). The validator (`scripts/validate_skills.sh`) emits a warning when the field is missing during the one-release grace period; subsequent releases convert the warning to a hard failure.

### Cross-reference

- IEC 62304 §5.3 source: `project/.claude/rules/compliance/iec-62304.md`
- ISO 14971 risk-management context: `project/.claude/rules/compliance/iso-14971.md`
- Validator: `scripts/validate_skills.sh`
- Invariant: `~/.claude/skills/_internal/_shared/invariants.md`
