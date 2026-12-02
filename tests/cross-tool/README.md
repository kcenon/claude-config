# Cross-Tool Checks

Fixtures and two runner scripts that show what Claude Code and Codex CLI do at the points the tool-neutral layout relies on. The results are recorded in [docs/design/tool-neutral-layout.md](../../docs/design/tool-neutral-layout.md#run-results).

These runs are manual. They need each tool signed in and they call a model, so they are not part of CI. Repeat them when a tool is upgraded and a later stage depends on one of the answers.

## What Is Here

| Path | Check | What it does |
|---|---|---|
| `hooks/exit2-reason.sh` | 1, 8 | Records the hook input, prints a reason to stderr, exits 2 |
| `hooks/exit2-silent.sh` | 2 | Records the hook input, prints nothing, exits 2 |
| `hooks/json-deny.sh` | 3 | Records the hook input, prints a JSON decision of `deny`, exits 0 |
| `hooks/json-ask.sh` | 3 | Records the hook input, prints a JSON decision of `ask`, exits 0 |
| `hooks/record-only.sh` | 4 | Records the hook input, exits 0 |
| `agents/ro-writer.toml` | 5 | Codex agent file with `sandbox_mode = "read-only"` |
| `agents/unknown-key.toml` | 6 | Codex agent file with a key Codex does not know |
| `skills/cross-tool-probe/SKILL.md` | 7 | Skill with Claude-only frontmatter keys and a token in its body |
| `run-claude.sh`, `run-codex.sh` | all | Build a temporary project, run the tool once, print the outcome |
| `show-input.py` | 4 | Prints the fields of a recorded hook input |

A hook fixture writes one file, the hook input, into the directory named by `CROSS_TOOL_OUT`, which the runner sets to a directory it has just created. The command the model is asked to run is `touch <temporary project>/marker`. Whether that file exists afterwards is the evidence that the command ran; the model's reply is the evidence of what reached the model. No fixture changes anything outside the temporary directory.

## How to Run

```sh
# Claude Code: checks 1 to 4 and 7
tests/cross-tool/run-claude.sh exit2-reason
tests/cross-tool/run-claude.sh exit2-silent
tests/cross-tool/run-claude.sh json-deny
tests/cross-tool/run-claude.sh json-ask
tests/cross-tool/run-claude.sh record-only
tests/cross-tool/run-claude.sh skills

# Codex CLI: checks 1 to 8
tests/cross-tool/run-codex.sh exit2-reason
tests/cross-tool/run-codex.sh exit2-silent
tests/cross-tool/run-codex.sh json-deny
tests/cross-tool/run-codex.sh json-ask
tests/cross-tool/run-codex.sh record-only
tests/cross-tool/run-codex.sh agent-ro
tests/cross-tool/run-codex.sh agent-unknown
tests/cross-tool/run-codex.sh skills
tests/cross-tool/run-codex.sh untrusted-flag
tests/cross-tool/run-codex.sh untrusted-file
```

Each run prints the tool version, the operating system, the date, the temporary directory, whether the hook ran, whether the command ran, the model's reply and, for a hook, the recorded input fields. The temporary directory is left in place.

`CLAUDE_BIN` and `CODEX_BIN` name the binary to run; the default is `claude` and `codex` on `PATH`. Set them when the name on `PATH` is a wrapper script. A wrapper can add flags: on the machine of the first runs, the `codex` on `PATH` was a terminal wrapper that added `--dangerously-bypass-hook-trust`, which made an untrusted hook run and the `untrusted-*` results meaningless until the binary was named directly.

## How the Runs Reach the Tools

- **Claude Code**: the hook is registered in a settings file passed with `--settings`, in print mode (`-p`) with `--allowedTools "Bash(touch:*)"`. The user's own settings and hooks still load.
- **Codex CLI**: the hook is passed as a session flag, `-c hooks.PreToolUse=[...]`, to `codex exec` with `--dangerously-bypass-hook-trust`, because trust can only be given in the interactive `/hooks` browser. Nothing under `~/.codex` is edited; Codex still writes its own session state there.
- **Codex agent files**: a project's `.codex/` loads only when the project is trusted, and trust cannot be given with `-c` (`codex exec --trust` writes it to the user's configuration). The runner therefore declares the two roles with `-c agents.<name>.config_file=<file>`. That exercises the agent file, not the discovery of files under `.codex/agents/`.
- **Skills**: the probe is placed in the temporary project's `.agents/skills/`, not in `~/.agents/skills/`, so that nothing outside the temporary directory changes. For Claude Code a control skill under `.claude/skills/` shows that the method detects a skill at all.

## What These Runs Do Not Cover

- Check 8, second half: a hook whose script changes after it was trusted. Trust is given only in the interactive `/hooks` browser and is stored in the user's Codex home. To run it by hand: register `hooks/exit2-reason.sh` in `~/.codex/hooks.json` with an absolute path to a copy of the script, trust it in `/hooks`, confirm that it blocks, change the copy, and see whether the next session runs it, skips it or asks for review. Remove the entry afterwards.
- Windows. The fixtures are POSIX shell and were run on macOS only.
- Gemini CLI. No adapter is built for it in the epic.
