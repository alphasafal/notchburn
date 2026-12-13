#!/bin/bash
# Sends a sample Claude Code permission request to the running Notchburn island and prints
# the hook output. Useful for trying the Allow/Deny flow or recording a demo.
#   bash Scripts/demo-ask.sh                 # npm install left-pad, 30 s to answer
#   bash Scripts/demo-ask.sh "rm -rf dist" 20
set -euo pipefail
command="${1:-npm install left-pad}"
timeout="${2:-30}"
nb="${NB:-$(command -v nb || echo /Applications/Notchburn.app/Contents/Helpers/nb)}"
payload=$(/usr/bin/python3 -c 'import json,os,sys; print(json.dumps({"hook_event_name":"PermissionRequest","cwd":os.getcwd(),"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$command")
echo "Asking the notch about: $command (answer within ${timeout}s)…"
result=$(printf '%s' "$payload" | "$nb" --ask --timeout "$timeout")
case "$result" in
  *'"allow"'*) echo "✅ Allowed  $result" ;;
  *'"deny"'*) echo "⛔️ Denied   $result" ;;
  *) echo "↩︎  No answer: Claude Code would show its normal terminal prompt" ;;
esac
