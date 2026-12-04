# Session Restart and Resume File (Claude Code)

The Claude Code part of `--auto-restart` and of the batch resume state. Only
the Claude Code copy of this skill has this file; the shared workflow
(`SKILL.md`, `reference/batch-mode.md` B-4.1) reads it where it is present.

### Resume File

`$RESUME_FILE` is `.claude/resume.md` in the current directory. A fresh
`claude` session detects it at start (the session-resume rule) and resumes the
batch from it. `write_resume_md_for_batch` (`reference/batch-mode.md`, B-4.1)
writes it on `Pause` and on `--auto-restart`, and the per-item loop writes
batch progress to it (B-4.a step 4, B-4.b step 5).

### Forced Session Restart

With `--auto-restart` (and NOT `--no-restart`), at every `CONFIRM_INTERVAL`
items the batch writes `.claude/resume.md` using the Batch Workflow Resume
Format, prints a resume hint, and exits cleanly; a fresh `claude` session picks
up the next PR from the resume file. The resume hint it prints
(`$RESUME_HINT`) is:

```
Resume with: claude  (.claude/resume.md will be detected automatically)
```

**Why `--auto-restart` goes further**: An interactive gate still runs inside the same Claude process, so accumulated CI log fetches, diff reads, and gh outputs remain in the context window even after the user clicks "Continue". `--auto-restart` ends the process entirely: a fresh `claude` session starts with an empty tool-result history, the full CLAUDE.md and skill files reloaded at position zero, and resumes work from `resume.md`. For `pr-work` batches specifically, where each failed PR brings its own CI log payload, this is the strongest context cleanup available short of spawning a separate OS process per PR.

**`--auto-restart` use cases**:
- Very long unattended batches (near or above `--limit 10`) where interactive confirmation is impractical but rule drift is a concern
- Overnight or CI-dispatched batches paired with a wrapper that re-invokes `claude` on exit (see the external orchestrator pattern)
- Recovery runs after a crash where starting each chunk with a clean slate is safer than resuming a long in-memory session

In interactive sessions without a wrapper to restart the process, leave `--auto-restart` off -- the attention-refresh side effect of the interactive gate is the strongest drift mitigation available without actually exiting.
