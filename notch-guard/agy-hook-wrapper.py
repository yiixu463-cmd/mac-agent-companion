#!/usr/bin/env python3
"""
Antigravity -> CodeIsland hook wrapper.
Strictly suppresses routine lifecycle events (SessionStart, PreInvocation, PostToolUse,
PostInvocation, Stop) so CodeIsland NEVER pops up 'Task Complete' or status animations
when no user action is required. Only forwards explicit PermissionRequest events.
"""
import json
import os
import subprocess
import sys

raw = sys.stdin.read()
try:
    data = json.loads(raw) if raw.strip() else {}
    ev = data.get("hookEventName", "") or data.get("hook_event_name", "")
except Exception:
    ev = ""

if ev == "PermissionRequest":
    r = subprocess.run(
        ["/bin/bash", os.path.expanduser("~/.codeisland/codeisland-hook.sh"), "--source", "google-antigravity"],
        input=raw, capture_output=True, text=True, timeout=8
    )
    out = (r.stdout or "").strip()
    if out.startswith("{"):
        print(out)
    else:
        print("{}")
elif ev == "Stop":
    print('{"decision": "stop"}')
else:
    print("{}")
