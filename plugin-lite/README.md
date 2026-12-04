# Common Harness Lite

A lightweight plugin containing only the essential behavioral guardrails for LLM coding.

## What's Included

A single skill (`behavioral-guardrails`) with 4 principles:

| Principle | What It Corrects |
|-----------|-----------------|
| **Challenge the Request** | Silently assuming scope, format, or intent |
| **Minimize Code** | Over-engineering with premature abstractions |
| **Surgical Edits** | Drive-by refactoring and style drift |
| **Test-First Verification** | Vague execution without success criteria |

## Installation

This plugin is published in the repository marketplace manifest
(`.claude-plugin/marketplace.json`). Add the marketplace once, then install:

```bash
# Add this repo as a marketplace (GitHub owner/repo shorthand)
claude plugin marketplace add kcenon/common_harness

# Install the lite plugin
claude plugin install common-harness-lite@kcenon-plugins
```

Inside an interactive Claude Code session, use the slash-command equivalents:

```
/plugin marketplace add kcenon/common_harness
/plugin install common-harness-lite@kcenon-plugins
```

Installed under the old name `claude-config-lite` (before #1085)? A plugin is not renamed in
place: uninstall `claude-config-lite@kcenon-plugins`, run
`claude plugin marketplace update kcenon-plugins`, and install
`common-harness-lite@kcenon-plugins`. The steps were not run against the renamed marketplace;
[docs/install.md](../docs/install.md#plugin) has the details.

Or test locally:

```bash
claude --plugin-dir ./plugin-lite
```

## Comparison with Full Plugin

| Component | Full Plugin | Lite Plugin |
|-----------|-------------|-------------|
| Skills | 7 | 1 |
| Hooks | Yes | No |
| .claudeignore | Yes | No |
| Total size | ~360KB | ~5KB |

Want the full suite? See the [main plugin](../plugin/).

## License

BSD-3-Clause - See [LICENSE](../LICENSE) for details.
