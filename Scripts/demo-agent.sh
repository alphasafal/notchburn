#!/bin/bash
# Simulates one Claude Code turn through the same hooks a real session uses, so you can see
# (or record) the Live Activity, a permission request and the receipt without an agent.
#   bash Scripts/demo-agent.sh          # about 30 seconds
#   SPEED=2 bash Scripts/demo-agent.sh  # twice as fast
set -uo pipefail
nb="${NB:-$(command -v nb || echo /Applications/Notchburn.app/Contents/Helpers/nb)}"
speed="${SPEED:-1}"
session="demo-$RANDOM"
cwd="$PWD"
pause() { sleep "$(/usr/bin/python3 -c "print($1 / $speed)")"; }
hook() { # event tool key value
  /usr/bin/python3 -c 'import json,sys; e,t,k,v,s,c=sys.argv[1:]; d={"hook_event_name":e,"session_id":s,"cwd":c}
if t: d["tool_name"]=t; d["tool_input"]={k:v}
print(json.dumps(d))' "$1" "${2:-}" "${3:-x}" "${4:-}" "$session" "$cwd" | "$nb" --activity
}
step() { # tool key value seconds
  hook PreToolUse "$1" "$2" "$3"; pause "$4"; hook PostToolUse "$1" "$2" "$3"
}
echo "▶︎ Claude Code is working… watch the notch"
hook UserPromptSubmit
pause 1
step Read file_path "$cwd/Sources/Store.swift" 1.5
step Grep pattern "collapse" 1.2
step Edit file_path "$cwd/Sources/Store.swift" 2
step Edit file_path "$cwd/Sources/NotchView.swift" 2
step Bash command "swift build" 3
echo "⚠︎  Claude wants to delete a folder: deny it in the notch (or hold to allow)"
printf '%s' "{\"hook_event_name\":\"PermissionRequest\",\"session_id\":\"$session\",\"cwd\":\"$cwd\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"rm -rf ~/Projects/old-site\"}}" \
  | "$nb" --ask --timeout 30 >/dev/null
step Edit file_path "$cwd/README.md" 1.5
step Bash command "swift test" 3
hook Stop
echo "✓ Done. Click the glowing island for the receipt, then Share card"
