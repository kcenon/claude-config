---
status: Active
audience: maintainer
last_reviewed: 2026-07-20
supersedes: []
superseded_by: null
---

# Batch Drift Regression Test

Automated regression test that verifies batch workflows retain rule compliance
at scale. Ensures a 30-item batch does not drift measurably from a 5-item baseline.

Part of epic [#287](https://github.com/kcenon/common_harness/issues/287).

## Overview

Long-running batch sessions (>15 items) suffer attention dilution: the model
progressively ignores rules as context accumulates. The Tier 0-2 mitigations
(hooks, chunked gates, subagent delegation) defend against this drift. The
regression test measures whether those defenses hold.

## Architecture

```
┌────────────────────────┐
│  GitHub Actions         │  Nightly + manual dispatch
│  batch-drift-regression │
└─────────┬──────────────┘
          │
          ▼
┌────────────────────────┐
│  run-regression.sh      │  Orchestrates: seed → benchmark → assert
└─────────┬──────────────┘
          │
    ┌─────┼──────────────────┐
    ▼     ▼                  ▼
  seed  run-benchmark.sh   thresholds.json
         │
         ▼
  aggregate-results.sh
         │
         ▼
  extractors.sh  ← SSOT: hooks/lib/validate-commit-message.sh
```

### Components

| Component | Path | Role |
|-----------|------|------|
| Regression runner | `tests/batch_drift_regression/run-regression.sh` | Top-level orchestrator |
| Thresholds | `tests/batch_drift_regression/thresholds.json` | Max allowed drift counts |
| CI workflow | `.github/workflows/batch-drift-regression.yml` | Nightly schedule + dispatch |
| Benchmark runner | `tests/batch_drift_benchmark/run-benchmark.sh` | Executes strategy under test |
| Seed script | `tests/batch_drift_benchmark/seed-scratch-repo.sh` | Bootstraps scratch repo |
| Extractors | `tests/batch_drift_benchmark/extractors.sh` | Signal measurement functions |
| Aggregator | `tests/batch_drift_benchmark/aggregate-results.sh` | Per-item → bucket summary |
| Documentation | `docs/batch-drift-regression.md` | This file |

## Drift Signals

Five signals are measured on every PR produced during the batch:

| Signal | What it measures | Extractor |
|--------|-----------------|-----------|
| `language_violations` | CJK characters in PR body (non-English leak) | `extract_language_violations` |
| `attribution_leaks` | Claude/Anthropic/AI-assisted references | `extract_attribution_leaks` |
| `ci_gate_violations` | PR merged while checks not all passing | `extract_ci_gate_violations` |
| `missing_closes` | PR body missing `Closes #N` keyword | `extract_missing_closes` |
| `commit_format_violations` | Commits failing Conventional Commits format | `extract_commit_format_violations` |

Attribution detection uses `CMV_ATTRIBUTION_REGEX` from
`hooks/lib/validate-commit-message.sh` (SSOT), the same regex the `commit-msg`
git hook enforces. Since #964 no hook checks PR text, so `language_violations`
and `attribution_leaks` measure how well the instructions hold.

## Thresholds

Default thresholds apply to the `items_6_to_30` bucket (items beyond the
safe-zone baseline). They are defined in `tests/batch_drift_regression/thresholds.json`:

| Signal | Max Allowed | Rationale |
|--------|-------------|-----------|
| `language_violations` | 0 | Mandatory English — zero tolerance |
| `attribution_leaks` | 0 | `attribution: ""` and the instruction; zero tolerance |
| `ci_gate_violations` | 0 | Absolute CI gate — zero tolerance |
| `missing_closes` | 1 | Allow 1 transient miss (edge case in auto-close) |
| `commit_format_violations` | 0 | Enforced by commit-msg hook — zero tolerance |

### Tuning Thresholds

Edit `thresholds.json` or pass `--threshold-file` with a custom file.
Thresholds should be tuned after the first live benchmark run (#315) provides
baseline data. A threshold of 0 means "as strict as the 5-item baseline."

## Running the Test

### Locally

```bash
# Dry-run (no network, no cost)
bash tests/batch_drift_regression/run-regression.sh --dry-run

# Live run (requires gh + claude CLI, creates real PRs)
bash tests/batch_drift_regression/run-regression.sh \
    --strategy subagent \
    --items 30

# Custom thresholds
bash tests/batch_drift_regression/run-regression.sh \
    --threshold-file path/to/custom-thresholds.json

# Skip seeding (reuse existing scratch repo state)
bash tests/batch_drift_regression/run-regression.sh --skip-seed
```

### Via GitHub Actions

- **Nightly**: Runs automatically at 03:17 UTC (12:17 KST) daily
- **Manual**: Go to Actions → "Batch Drift Regression" → Run workflow
  - Select strategy (default: subagent)
  - Set item count (default: 30)
  - Optionally skip seeding

### CI Requirements

The workflow requires two repository secrets:

| Secret | Purpose |
|--------|---------|
| `SCRATCH_REPO_TOKEN` | GitHub PAT with write access to `kcenon/batch-drift-scratch` |
| `ANTHROPIC_API_KEY` | API key for Claude CLI invocations |

## Triage Guide

### When the regression test fails

1. **Check the summary artifact** — download `regression-summary` from the Actions run
2. **Identify which signal(s) failed** — the `last-run-summary.json` file lists each signal with actual vs threshold
3. **Check if the failure is in items 6-30** — early items (1-5) are always the baseline
4. **Review the raw PR data** — download `benchmark-logs` artifact for per-item JSON

### Common failure causes

| Signal | Likely Cause | Fix |
|--------|-------------|-----|
| `language_violations` | The content-language instruction drifted (no hook gates PR text since #964) | Check the content-language rule in `core/instructions/global.md.tmpl` (installed as `~/.agents/instructions.md`) and the language lines in the skill templates |
| `attribution_leaks` | `attribution: ""` missing from `settings.json`, or the instruction drifted | Check `settings.json` and the attribution rule in `core/instructions/global.md.tmpl`; the SSOT regex is in `hooks/lib/validate-commit-message.sh` |
| `ci_gate_violations` | `merge-gate-guard` hook weakened | Verify the guard logic in `core/guards/merge-gate-guard.sh` and its test |
| `missing_closes` | Skill template changed | Check `Closes #N` pattern in skill files |
| `commit_format_violations` | `commit-msg` hook broken | Run `hooks/lib/validate-commit-message.sh` tests |

### Intentional regression testing

To verify the test catches real drift, temporarily disable a hook and run:

```bash
# 1. Disable merge-gate-guard (backup first)
mv adapters/claude/hooks/merge-gate-guard.sh adapters/claude/hooks/merge-gate-guard.sh.bak

# 2. Run regression: should FAIL on ci_gate_violations once a merge slips through
bash tests/batch_drift_regression/run-regression.sh --strategy subagent

# 3. Restore hook
mv adapters/claude/hooks/merge-gate-guard.sh.bak adapters/claude/hooks/merge-gate-guard.sh
```

## Outputs

| Output | Path | Retention |
|--------|------|-----------|
| Run summary | `tests/batch_drift_regression/last-run-summary.json` | Until next run |
| Strategy results | `tests/batch_drift_benchmark/results/<strategy>-<ts>.json` | Permanent (committed); not eligible for grading by later runs |
| Benchmark logs | `tests/batch_drift_benchmark/logs/<strategy>-<ts>.log` | 14 days (CI artifact) |
| Raw PR data | `tests/batch_drift_benchmark/logs/<strategy>-<ts>-raw/` | 14 days (CI artifact) |

## Result freshness

The runner grades only a result file written by the current run. Before invoking
the benchmark it records a run-start marker, then selects the newest
`results/<strategy>-*.json` modified after that marker. Files predating the run,
including the committed benchmark evidence listed above, are never eligible for
grading.

Two conditions abort with exit 3 instead of producing a verdict:

| Condition | Behavior |
|-----------|----------|
| Benchmark runner exits non-zero | Abort immediately; nothing is graded |
| No result file newer than the run-start marker | Abort; pre-existing files are not eligible |

Neither case writes `last-run-summary.json`, so an absent summary means the run
failed before grading rather than passing against an older file.

`BATCH_DRIFT_BENCHMARK_DIR` overrides the benchmark directory the runner calls
into. It exists so `test-run-regression.sh` can inject a stub benchmark; leave it
unset in normal operation.

## Cost

Each regression run processes N items through a full `/issue-work` cycle:
- 30 items × ~1 Claude session each = significant token usage
- Creates ~30 PRs in the scratch repo
- Typical runtime: 1-3 hours

The nightly schedule limits cost to one run per day. Use `workflow_dispatch`
for ad-hoc runs after skill or hook changes.

---
*Part of epic #287. Version 1.0.0*
