#!/bin/bash
# Sends a sample Claude Code permission request to the running Notchburn island and prints
# the hook output. Handy for trying the flow or recording a demo, no agent needed.
#
#   bash Scripts/demo-ask.sh safe      # 🟢 npm test, with "Always allow"
#   bash Scripts/demo-ask.sh change    # 🟠 npm install left-pad
#   bash Scripts/demo-ask.sh danger    # 🔴 rm -rf ~/Projects/old-site (hold to allow)
#   bash Scripts/demo-ask.sh edit      # 🟠 a code edit with a red/green diff
#   bash Scripts/demo-ask.sh "git push --force origin main"   # any command
#   bash Scripts/demo-ask.sh danger 20 # answer within 20 s (default 30)
set -euo pipefail
preset="${1:-safe}"
timeout="${2:-30}"
nb="${NB:-$(command -v nb || echo /Applications/Notchburn.app/Contents/Helpers/nb)}"
payload=$(/usr/bin/python3 - "$preset" <<'PY'
import json, os, sys
preset = sys.argv[1]
def bash(cmd, rule=None):
    p = {"hook_event_name": "PermissionRequest", "cwd": os.getcwd(), "tool_name": "Bash",
         "tool_input": {"command": cmd}}
    if rule:
        p["permission_suggestions"] = [{"type": "addRules", "behavior": "allow",
            "destination": "session", "rules": [{"toolName": "Bash", "ruleContent": rule}]}]
    return p
presets = {
    "safe": bash("npm test", "npm test"),
    "change": bash("npm install left-pad", "npm install left-pad"),
    "danger": bash("rm -rf ~/Projects/old-site"),
    "edit": {"hook_event_name": "PermissionRequest", "cwd": os.getcwd(), "tool_name": "Edit",
             "tool_input": {"file_path": os.path.join(os.getcwd(), "src/checkout.ts"),
                            "old_string": "const total = items.reduce((s, i) => s + i.price, 0)\nreturn total",
                            "new_string": "const total = items.reduce((s, i) => s + i.price * i.qty, 0)\nconst tax = total * 0.18\nreturn total + tax"}},
}
print(json.dumps(presets.get(preset) or bash(preset)))
PY
)
echo "Asking the notch ($preset). Answer within ${timeout}s…"
result=$(printf '%s' "$payload" | "$nb" --ask --timeout "$timeout")
case "$result" in
  *updatedPermissions*) echo "✅ Allowed, and Claude Code won't ask again for this" ;;
  *'"allow"'*) echo "✅ Allowed" ;;
  *'"deny"'*) echo "⛔️ Denied" ;;
  *) echo "↩︎  No answer: Claude Code would show its normal terminal prompt" ;;
esac
[ -n "${VERBOSE:-}" ] && echo "$result"
exit 0
