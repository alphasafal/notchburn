#!/bin/bash
# The Notchburn demo, scene by scene, for recording a video in one take.
# Start your screen recording, then run this in a Terminal window you keep small and to the side:
#
#   curl -fsSL https://raw.githubusercontent.com/alphasafal/notchburn/main/Scripts/demo-showcase.sh -o demo-showcase.sh
#   bash demo-showcase.sh
#
# Each scene waits for Return and tells you what to do. Nothing here runs a real command:
# the "agent" is simulated through the same hooks Claude Code uses.
set -uo pipefail
nb="${NB:-$(command -v nb || echo /Applications/Notchburn.app/Contents/Helpers/nb)}"
session="showcase-$RANDOM"
project="$HOME/Projects/notchburn-demo"
samples="${TMPDIR:-/tmp}/notchburn-samples"
raw="https://raw.githubusercontent.com/alphasafal/notchburn/main/docs"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
cue() { printf '\n\033[38;5;208m● %s\033[0m\n  %s\n' "$1" "$2"; }
wait_return() { printf '\033[2m  Press Return when ready…\033[0m'; read -r; }
pause() { sleep "$1"; }
json() { /usr/bin/python3 -c "$1" "${@:2}"; }

hook() { # event [tool key value]
  json 'import json,sys; e,s,c,t,k,v=sys.argv[1:7]; d={"hook_event_name":e,"session_id":s,"cwd":c}
if t: d["tool_name"]=t; d["tool_input"]={k:v}
print(json.dumps(d))' "$1" "$session" "$project" "${2:-}" "${3:-x}" "${4:-}" | "$nb" --activity
}
step() { hook PreToolUse "$1" "$2" "$3"; pause "$4"; hook PostToolUse "$1" "$2" "$3"; }
ask() { # payload → prints the decision
  local out
  out=$(printf '%s' "$1" | "$nb" --ask --timeout 45)
  case "$out" in
    *updatedPermissions*) echo "  → Always allowed" ;;
    *'"allow"'*) echo "  → Allowed" ;;
    *'"deny"'*) echo "  → Denied" ;;
    *) echo "  → No answer (Claude Code would ask in the terminal)" ;;
  esac
}

# Preflight
[ -x "$nb" ] || { echo "Notchburn's nb helper wasn't found. Install Notchburn in /Applications first."; exit 1; }
pgrep -qf "Notchburn.app/Contents/MacOS/Notchburn" || { echo "Open Notchburn first (the flame in the menu bar), then run this again."; exit 1; }
mkdir -p "$samples"
for f in dinner-bill.pdf sales.csv; do
  [ -f "$samples/$f" ] || curl -fsSL "$raw/$f" -o "$samples/$f" || true
done
clear
bold "🔥 Notchburn demo: 6 scenes, about 75 seconds of footage"
echo "  Tip: Do Not Disturb on, desktop clean, this window small in a corner."

cue "SCENE 1 · The notch" "Slowly move the pointer onto the notch. It opens. Move away, and it closes."
wait_return

cue "SCENE 2 · Live Activity" "Hands off. Watch the notch: Claude Code is 'working'."
wait_return
hook UserPromptSubmit
pause 1
step Read file_path "$project/Sources/Cart.swift" 1.6
step Grep pattern "total" 1.2
step Edit file_path "$project/Sources/Cart.swift" 1.8
step Bash command "swift build" 2.4

cue "SCENE 3 · Danger" "A red card appears. Try one quick click on 'Hold to allow' (nothing happens), then click Deny."
ask "$(json 'import json,sys; print(json.dumps({"hook_event_name":"PermissionRequest","session_id":sys.argv[1],"cwd":sys.argv[2],"tool_name":"Bash","tool_input":{"command":"rm -rf ~/Projects/old-site"}}))' "$session" "$project")"
step Bash command "ls ~/Projects" 1.2

cue "SCENE 4 · See the diff" "An edit card with a red/green diff. Pause on it for a beat, then click Allow."
ask "$(json 'import json,sys; print(json.dumps({"hook_event_name":"PermissionRequest","session_id":sys.argv[1],"cwd":sys.argv[2],"tool_name":"Edit","tool_input":{"file_path":sys.argv[2]+"/Sources/Cart.swift","old_string":"func total(items: [Item]) -> Double {\n  items.reduce(0) { $0 + $1.price }\n}","new_string":"func total(items: [Item]) -> Double {\n  let sum = items.reduce(0) { $0 + $1.price * $1.qty }\n  return sum * 1.18  // incl. tax\n}"}}))' "$session" "$project")"
step Edit file_path "$project/Sources/Cart.swift" 1.2
step Bash command "swift test" 2.6
hook Stop

cue "SCENE 5 · The receipt" "The notch glows. Click it: the receipt opens. Scroll a little, click Share card, then paste (⌘V) into an X post draft."
wait_return

cue "SCENE 6 · Tiny apps" "1) Press ⌥Space, type '25 min focus', Return, click Pin.  2) Drag dinner-bill.pdf onto the notch → Open locally → slide to 5 people.  3) Drag sales.csv onto the notch → switch to Line."
open -R "$samples/dinner-bill.pdf" 2>/dev/null || echo "  Samples are in $samples"
wait_return

bold "✓ That's a wrap. Stop the recording (⌘⌃Esc or the stop button in the menu bar)."
