# Verification for 0.4.0

Built for arm64 with Swift 6.4.2 and the macOS 27.3 SDK on December 13, 2026. Dependencies were resolved from GitHub and pinned in `Package.resolved` (OpenUI 1.3.0, swift-syntax 604.0.0).

## Automated

- `swift test` passes: **143 logic checks** and offscreen render snapshots of every island state.
- New in 0.3:
  - end-to-end bridge delivery of about 30 KB of coloured, multi-byte output in order
  - single-owner bridge lock
  - UTF-8 carry across reads
  - Jest, XCTest and Swift Testing summary parsing, absolute file links
  - file:line detection that ignores host:port
  - IPv6 loopback
  - offline durations
  - locale-aware amounts
  - ranked bill totals
  - stray CSV quotes
  - island canvas fit
- The snapshot test polls for completion instead of sleeping a fixed time.
- `swift format lint --strict` is clean.
- `Scripts/package.sh` builds and signs `Notchburn.app` and the bundled `nb` helper (ad-hoc), passes `codesign --verify --strict --deep`, and produces a DMG that `hdiutil verify` accepts.

## Manual smoke tests (from Terminal)

- `nb sh -c 'echo out; echo err >&2; exit 3'` passes through both streams and exits 3.
- `nb sh -c 'kill -TERM $$'` exits 143. SIGINT sent to `nb` is forwarded to the child's process group (the child traps it and exits 130).
- A pipe into `head` doesn't kill `nb`.
- `echo '{"hook_event_name":"Stop"}' | nb --notify` exits 0 whether or not the app is running.

## Still to verify on hardware

- **Hover and animation feel** on notched 14"/16" MacBook Pros and the M5 Air, and on a Mac without a notch.
- External displays with both "Show island on" options.
- Live providers (OpenUI Gateway, OpenRouter, Ollama), calendar, reminders, location and OCR.
- Open at login from `/Applications`.
- Energy use with a pinned live query.
- VoiceOver.
- A clean install on a fresh Mac.

Preview builds are ad-hoc signed and not notarized.

## Manual checklist

1. Hover the notch slowly in and out at its edges. The island should open after a short pause and never flicker. Turn off **Open when hovering** and confirm that only a click opens it.
2. Ask “10 minute timer”, pin it, relaunch the app and check the remaining time. Let a 5-second timer finish and listen for the chime.
3. Start a live question, click into another app and watch the island show “Building…” and then glow.
4. Run `nb npm test` with a failing test, then press Ctrl-C mid-run. The island should never stay on “Running”.
5. Add the Claude Code hooks from the README and finish an agent turn.
