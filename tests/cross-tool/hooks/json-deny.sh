#!/bin/sh
# Check 3: record the hook input, then print a JSON decision of "deny" and exit 0.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cross-tool fixture: denied, token deny-5528"}}'
