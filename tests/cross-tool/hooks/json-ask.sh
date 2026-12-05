#!/bin/sh
# Check 3: record the hook input, then print a JSON decision of "ask" and exit 0.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"cross-tool fixture: ask, token ask-6639"}}'
