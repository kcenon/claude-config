#!/bin/sh
# Checks 1 and 8: record the hook input, then block with exit code 2 and a reason on stderr.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
echo "cross-tool fixture: blocked, token reason-4417" >&2
exit 2
