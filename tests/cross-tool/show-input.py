"""Print the fields of a recorded hook input that the design relies on."""

import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)

tool_input = data.get("tool_input")
command = tool_input.get("command") if isinstance(tool_input, dict) else None

print(f"  keys:               {', '.join(sorted(data))}")
print(f"  tool_name:          {data.get('tool_name')!r}")
print(f"  tool_input.command: {command!r}")
print(f"  hook_event_name:    {data.get('hook_event_name')!r}")
print(f"  cwd:                {data.get('cwd')!r}")
