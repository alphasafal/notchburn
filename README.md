<div align="center">

<img src="docs/Demo.gif" alt="A focus timer streams into the notch panel, then shrinks into a live pin" width="720">

# Notchburn

**Your MacBook notch, turned into tiny live apps.**
Ask a question, drop a file or run a command, and get a native, interactive SwiftUI widget that grows out of the notch, not a wall of chat text.

[![CI](https://github.com/alphasafal/notchburn/actions/workflows/build.yml/badge.svg)](https://github.com/alphasafal/notchburn/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/alphasafal/notchburn?include_prereleases&sort=semver)](https://github.com/alphasafal/notchburn/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Built with OpenUI](https://img.shields.io/badge/built%20with-OpenUI-ff6e36)](https://github.com/thesysdev/openui)

[Download](https://github.com/alphasafal/notchburn/releases/latest) · [Features](#features) · [Agents & terminal](#your-terminal-and-ai-agents-in-the-notch) · [How it works](#how-it-works) · [Contributing](CONTRIBUTING.md)

</div>

---

## Why

Every other notch app ships the same fixed widgets: music, a file tray, a calendar. Notchburn **generates the right interface for the moment**:

| You do this | The notch becomes |
| --- | --- |
| Type “25 min focus” | A running timer you can pause, pin and glance at |
| Drop a restaurant bill PDF | A split calculator with a people slider and a copy-ready message |
| Drop a CSV | An interactive bar or line chart. Hover a point to read it |
| Run `nb npm test` | A pass/fail summary with one-click jumps to the failing line |
| Claude Code wants to run `npm install` | The notch asks **Allow / Deny**, so you never have to switch back to the terminal |
| Claude Code is working | A Live Activity: *✏️ Editing Store.swift · 14 steps · 2m 31s* |
| Claude Code finishes | An **OpenUI receipt**: files changed, commands, approvals, dangers stopped, plus a **share card** |

Answers stream in as real SwiftUI controls, rendered by the [OpenUI](https://github.com/thesysdev/openui) runtime. They are not web views or screenshots.

## Features

- **A Dynamic Island that feels native.** The island morphs out of the hardware cutout with one spring animation. Hover is stable and never flickers. Haptic ticks, Reduce Motion and Increase Contrast are all respected.
- **Live pins.** Pin any answer and it stays in the notch: a countdown, a refreshing Mac-status readout, a chart. Scroll sideways to cycle up to three pins.
- **Works offline.** Timers, bill splitting, CSV charts, PDF text and image OCR run on your Mac with no account.
- **Bring your own model.** OpenUI Gateway, OpenRouter, any OpenAI-compatible endpoint, or **local Ollama** with no key. Keys live in the Keychain.
- **Mac actions, with your OK.** Add calendar events and reminders, open a file at a line in VS Code, Cursor or Xcode, copy text. Every action asks first.
- **Polite by design.** Answers keep building while you work, and the island glows when one is ready. Command results park in the island and never cover your screen. Hidden in full screen if you want.
- **Light.** Settles to **0% CPU and about 50 MB of memory** when idle (release build on Apple silicon), with no polling loops.
- **Private.** No analytics, no telemetry. You see exactly what is sent before a file leaves your Mac.

## Install

1. Download **Notchburn.dmg** from [Releases](https://github.com/alphasafal/notchburn/releases/latest) and drag Notchburn to **Applications**.
2. Open it. Preview builds are ad-hoc signed and not yet notarized. If macOS blocks the first launch, check the source, then use **System Settings → Privacy & Security → Open Anyway**.
3. Hover the notch, click the flame in the menu bar, or press **⌥ Space**.

> Requires macOS 14 or later. Built for Apple silicon. On Macs without a notch, Notchburn shows a slim pill at the top of the screen.

<details>
<summary><b>Build from source</b></summary>

```sh
git clone https://github.com/alphasafal/notchburn.git
cd notchburn
swift run Notchburn          # run from source
swift test                   # 143 checks + render snapshots
bash Scripts/package.sh      # dist/Notchburn.dmg
```

Needs Xcode 27 (Swift 6.4). The first build fetches OpenUI 1.3.0 and SwiftSyntax.
</details>

## Try it

| Shortcut | Action |
| --- | --- |
| **⌥ Space** | Open or close (switch to ⇧⌥ Space in Settings) |
| **Esc** | Collapse |
| **⌘N** | New question |
| **⌘[** | Back to the previous answer |
| **⌘,** | Settings |

- **Bill:** drop [`docs/dinner-bill.pdf`](docs/dinner-bill.pdf) → **Open locally** → slide from 4 to 5 people → **Copy message**. Amounts use your Mac's currency, with UPI wording for INR.
- **Chart:** drop [`docs/sales.csv`](docs/sales.csv) → switch columns and bar/line → click a point to keep it.
- **Live:** **Settings → Provider**, choose *Local Ollama* (no key) or paste a key. Ask “weather in Pune and should I carry an umbrella?”

## Your terminal and AI agents in the notch

Install the helper from the flame menu (**Install command-line tool…**). Then prefix any command with `nb`:

```sh
nb npm test        # Jest, Vitest, pytest, cargo, mocha, XCTest and Swift Testing
nb swift build     # file:line errors become "Open in editor" buttons
```

`nb` passes stdout, stderr and the exit code through unchanged. While it runs, the island shows live progress. When it finishes, you get a ✓ or ✕ Live Activity.

### Approve Claude Code from the notch

When Claude Code needs permission to run a command or edit a file, the island drops down and tells you, in plain English, what's about to happen:

- 🟢 **SAFE**, e.g. *Runs your checks or tests*. One click to allow, or **Always allow “npm test”** so it never asks again.
- 🟠 **CHANGES**, e.g. *Adds left-pad to your project*. For file edits you see a **red/green diff** of the exact change before you decide.
- 🔴 **DANGER**, e.g. ***Deletes “old-site” and everything inside it***. The notch glows red, plays an alert, and Allow becomes **Hold to allow**. Danger is never allowed permanently.

Ratings are made on your Mac by fixed rules, instantly and privately, with no AI call. They're deliberately cautious. A command is only green when every part of it can be read and is known not to change anything. Anything with hidden parts (`$(…)`, variables, escapes) is never green. Ratings are guidance to help you decide, not a sandbox: you're still the one who approves. Add this to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "PermissionRequest": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "nb --ask", "timeout": 60 }] }
    ],
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "nb --activity" }] }],
    "PreToolUse": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "nb --activity" }] }],
    "PostToolUse": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "nb --activity" }] }],
    "Stop": [{ "hooks": [{ "type": "command", "command": "nb --activity" }] }]
  }
}
```

### Live Activity and receipts

With the `nb --activity` hooks, the island shows what Claude is doing right now, like a Dynamic Island Live Activity: *✏️ Editing Store.swift · 14 steps · 2m 31s*. When the turn ends, it glows and chimes. Click it for the **receipt**: an OpenUI-rendered card with time taken, steps, files changed (click to open in your editor), commands run, what you approved, and any dangerous commands Notchburn stopped. **Share card** copies a branded image of the turn to paste into X or LinkedIn. `nb --activity` adds about 8 ms per tool call, never prints anything (so it can't change a decision), and never sends file contents. Commands are cut to their first line, and secrets it recognizes (tokens, keys, passwords) are masked as •••. Each Claude Code session gets its own Live Activity, and the receipt counts only tool calls that actually finished.

- **Safe by design.** Only a single, real mouse click can approve. Keystrokes never reach the island. Each card waits 0.7 s after it reaches the front, so a click aimed at the previous one can't land on Allow. You see the exact command, not the agent's description of it. Hidden characters are shown, and anything cut or disguised can only be denied or sent to the terminal.
- **Always allow is narrow.** It only saves Claude Code's own suggestion for a specific rule like `Bash(npm test)`. It never saves a whole tool, a permission-mode change or new directories.
- **Try it without an agent:** `bash Scripts/demo-ask.sh safe`, or `change`, `danger`, `edit`, or any command in quotes. `bash Scripts/demo-agent.sh` plays a whole simulated turn: Live Activity, a dangerous request, then the receipt.
- **Never blocks the agent.** If you don't answer within 45 s (`nb --ask --timeout 90` to change), if you click **Terminal**, or if Notchburn isn't running, `nb` steps aside and Claude Code shows its usual prompt.
- Works with `PreToolUse` hooks too. The `Stop` hook makes the island glow with “Agent finished”, and any script can do the same: `nb --notify "Deploy finished 🚀"`.

## How it works

```mermaid
flowchart LR
  Q[Question] --> M[Your model]
  D[Dropped file] -->|reviewed| L[On-device program]
  D -->|approved| M
  C[nb / agent hooks] --> L
  M -->|OpenUI Lang stream| R[OpenUI runtime]
  L --> R
  R --> V[Native SwiftUI widgets]
  V --> P[Live pin in the notch]
  V --> X[Confirmed Mac action]
```

- **Rendering:** OpenUI owns parsing, state bindings, actions and refresh intervals. Notchburn supplies 22 SwiftUI components, 7 actions and 6 read-only tools (`Sources/Notchburn/Stream/Library.swift`).
- **The island:** the window is a fixed, click-through canvas. Only the SwiftUI `NotchShape` morphs, so tracking areas never rebuild mid-animation and hover can't oscillate. Hover uses geometric hysteresis with a short exit grace period (`Sources/Notchburn/Notch/Surface.swift`).
- **The bridge:** `nb` talks to the app over an owner-only Unix socket with a per-session token. Packets are sized after encoding and retried on back-pressure, and UTF-8 is never split (`Sources/Bridge`).
- **Untrusted input:** model output, file text and terminal output are treated as data. They're embedded only as escaped literals, never as code.

## Privacy & security

No telemetry. Live requests send only your question, time zone, the previous answer (without local-only data such as calendar titles) and any file text you approved. Details are in [PRIVACY.md](PRIVACY.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Roadmap

A `notchburn://` URL scheme and Shortcuts actions, a file shelf, Now Playing, an energy dashboard, a Homebrew cask and notarized builds. See [ROADMAP.md](ROADMAP.md) and vote with 👍 on issues.

## Contributing

PRs are welcome, and new widgets are the easiest place to start. Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md). If Notchburn makes your notch useful, a ⭐ helps other Mac users find it.

## License

[MIT](LICENSE). The bundled OpenUI runtime has its own [MIT notice](Resources/OpenUI-LICENSE.txt). Built for [#BurnTheChat](https://www.burnthechat.com/) with [@openuidev](https://x.com/openuidev).
