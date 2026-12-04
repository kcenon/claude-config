# `gh` and the Claude Code Sandbox

The Claude Code part of the TLS and sandbox note in Step 8 of `SKILL.md`
(TLS/Sandbox Error Handling). Only the Claude Code copy of this skill has this
file; the shared workflow reads it where it is present.

The profile `env` sets `SSL_CERT_FILE` / `SSL_CERT_DIR`, so `git` / `curl` succeed inside the sandbox. `gh` on macOS ignores them; it runs outside the sandbox through `sandbox.excludedCommands`, which matches only a call that is `gh` alone, so follow the `gh` invariant in `~/.claude/CLAUDE.md`.
