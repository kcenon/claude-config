#!/bin/sh
# Check 2: record the hook input, then exit 2 and print nothing.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
exit 2
