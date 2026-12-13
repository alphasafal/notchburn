# Contributing to Notchburn

Thanks for wanting to make the notch more useful. Bug reports, widgets, docs and polish are all welcome.

## Quick start

```sh
git clone https://github.com/alphasafal/notchburn.git
cd notchburn
swift build
swift run Notchburn      # launches the menu bar app from source
swift test
```

You need Xcode 27 (Swift 6.4) on macOS 14 or later. The first build fetches OpenUI 1.3.0 and SwiftSyntax.

## Project layout

| Path | What lives there |
| --- | --- |
| `Sources/Notchburn/Notch` | Panel window, notch geometry, hover and animation (`Surface`, `NotchView`, `NotchShape`) |
| `Sources/Notchburn/Islands` | `Store`: the main-actor state machine (modes, pins, history, timers) |
| `Sources/Notchburn/Components` | SwiftUI widgets exposed to OpenUI Lang (`Widgets.swift`, `Files.swift`) |
| `Sources/Notchburn/Stream` | Model client, component catalog, generated system prompt |
| `Sources/Notchburn/Drop` | Local PDF, image (OCR), CSV and text extraction |
| `Sources/Notchburn/Actions`, `Tools` | Confirmed Mac actions and read-only data providers |
| `Sources/Bridge`, `Sources/nb` | Authenticated local socket and the `nb` terminal wrapper |
| `Tests/NotchburnTests` | Logic checks and offscreen render snapshots |

## Workflow

1. Open or comment on an issue first for anything bigger than a small fix.
2. Branch from `main`: `feat/short-name`, `fix/short-name` or `docs/short-name`.
3. Keep commits focused and use [Conventional Commits](https://www.conventionalcommits.org):
   `feat(island): add media controls`, `fix(bridge): reject oversized packets`.
4. Run `swift test` and `swift format lint --strict -r Sources Tests` before pushing. GitHub-hosted runners don't ship Xcode 27 yet, so CI skips build and tests (with a warning) until they do. Your local `swift test` run is the gate.
5. Add a line under **Unreleased** in `CHANGELOG.md`.
6. Open a pull request. UI changes need a short screen recording.

## Adding a widget

1. Add an `@OpenUIComponent` view in `Sources/Notchburn/Components`.
2. Register it in `Catalog.library` (`Sources/Notchburn/Stream/Library.swift`).
3. Regenerate the system prompt:
   `swift run Notchburn --export-spec | node Scripts/prompt.mjs` (needs `@openuidev/lang-core@1.3.0`).
4. Add a check in `Tests/NotchburnTests/Checks.swift`.

## Design principles

- **Smooth first.** The panel window never resizes. Only the SwiftUI island morphs, with one spring. Respect Reduce Motion.
- **Local by default.** No telemetry. Every network call, permission and Mac action must be visible and confirmed.
- **Untrusted input.** Model output, file text and terminal output are data. Never interpolate them into OpenUI Lang without `literal(...)`.
- **Accessible.** Every control has a label. Check VoiceOver and Increase Contrast.

## Code of conduct

This project follows the [Code of Conduct](CODE_OF_CONDUCT.md). Be kind.
