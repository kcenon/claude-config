# Commit, Issue, and PR Settings (Claude Code)

The attribution and content-language rules for commits, issues and PRs are in the shared instructions, `~/.agents/instructions.md`, which `~/.claude/CLAUDE.md` imports. This file holds what only Claude Code reads.

Claude Code also enforces the no-attribution rule through `settings.json` (`attribution: ""`).

Conversation language (the language Claude uses to *talk to the user* and reason in `<thinking>`) is a separate axis governed by `conversation-language.md` and `settings.json` `language`. Artifact language ≠ conversation language: a Korean-speaking user may publish English-only PRs (or vice versa) depending on the policy above.
