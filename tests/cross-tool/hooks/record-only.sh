#!/bin/sh
# Check 4: record the hook input and let the tool call pass.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
exit 0
