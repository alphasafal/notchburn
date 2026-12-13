# Roadmap

Ranked by what Mac users ask for most in notch apps, and by what only a generated-UI notch can do.
👍 the matching issue to vote.

## Next (0.4)

- [ ] **Approve or deny agent tool calls from the notch.** A Claude Code `PreToolUse` hook through `nb --ask` shows the command with Allow/Deny buttons in the island. This needs a reply channel on the bridge.
- [ ] **`notchburn://` URL scheme and Shortcuts actions** so any app or script can push an OpenUI Lang widget or pin.
- [ ] **Energy budget.** Pause hidden queries and one-second timelines while the island is hidden, the screen is locked or the display sleeps. Publish idle CPU and energy numbers in the README.
- [ ] **Auto-hide while screen sharing** and during Focus modes.
- [ ] **Homebrew cask** (`brew install --cask notchburn`), plus Developer ID signing and notarization.
- [ ] **First-run tour** in the island (hover, drop, pin, connect a model), and a shortcut recorder.

## Later

- [ ] File shelf: hold ⌥ while dropping to park files, drag them out, AirDrop.
- [ ] Now Playing island with controls, plus optional volume, brightness and charging HUDs.
- [ ] Context-aware suggestions: offer a chart for a copied CSV, or a split for a downloaded receipt.
- [ ] Larger panel option and a resizable layout for tables.
- [ ] Persisted permission grants with a revoke list in Settings.
- [ ] Sandboxed XPC helper for PDF and OCR parsing.
- [ ] Packaging the SwiftUI OpenUI renderer as a reusable Swift package.
- [ ] More test runners (Swift Testing, Go, Gradle) and concurrent `nb` runs.
- [ ] Localization.

## Done in 0.3

Flicker-free hover with spring morphing, Live Activities, agent alerts, a timer chime, an Edit menu, open at login, notch-display anchoring and click-to-open. See the [changelog](CHANGELOG.md).
