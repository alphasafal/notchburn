# Changelog

All notable changes to Notchburn are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.4.0] - 2026-12-13

Notchburn becomes the control room for your AI coding agent.

### Added
- **Approve Claude Code from the notch.** `nb --ask` is a `PermissionRequest`/`PreToolUse` hook. The island shows the tool call with Allow, Deny and Terminal choices, and the decision goes back over a private, owner-only reply socket. Unanswered requests fall back to the terminal prompt after 45 s. Requests queue (up to five) and show over full-screen apps.
- **Risk badges.** Each request is rated SAFE, CHANGES or DANGER on device, with a plain-English reason. Danger requests glow red, play an alert and need press-and-hold. Ratings are conservative: anything with hidden parts is never SAFE.
- **Diff preview.** Edits and writes show a red/green line diff with +/- counts, computed on the full edit.
- **Always allow.** Saves Claude Code's own suggested rule (e.g. `Bash(npm test)`) so it stops asking. Only one exact allow rule for the same tool, kept on this Mac. Never wildcards, never for danger.
- **Agent Live Activity.** `nb --activity` hooks (UserPromptSubmit, PreToolUse, PostToolUse, Stop) show what Claude is doing in the island, with a step count and timer. Each session is tracked on its own, and interrupted turns go idle. The hook adds about 8 ms per call and masks secrets it recognizes.
- **Agent receipt.** When a turn ends, an OpenUI-rendered card shows time, steps, files changed (open in your editor), commands, approvals and dangerous commands stopped. It can be pinned or copied.
- **Share card.** Copies a branded image of the turn for posting.
- Demo scripts: `Scripts/demo-ask.sh` (presets `safe`, `change`, `danger`, `edit`) and `Scripts/demo-agent.sh` (a whole simulated turn).

### Security
- Only single, real pointer clicks can approve or deny, after a 0.7 s arming delay that resets whenever a card reaches the front. The collapsed panel can no longer take keyboard focus.
- Requests that were cut or contain hidden characters (newlines, ANSI, zero-width or bidi controls) are shown with visible markers and can only be denied or sent to the terminal.
- Every bypass found in two review rounds and a red-team round is kept as a regression test.

## [0.3.0] - 2026-12-13

### Added
- `nb --notify` makes the island glow with a message, and reads Claude Code / Codex hook payloads from stdin.
- Island Live Activities for answers still building, finished commands (✓/✕) and agent alerts.
- A timer completion chime, glow and haptic.
- Settings: Open at login, Open when hovering the notch (click-to-open mode), and Show island on the notch display or the pointer display.
- A hidden Edit menu, so ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z work in every text field, including the API key field.
- `nb --help`.
- Swift Testing summaries (added to XCTest counts for mixed packages). `nb --notify` also accepts Codex's JSON argument.
- An “Answer ready / Error” island state for answers that finish while collapsed.
- CI with lint, build, test and packaging; a draft GitHub Release for each `v*` tag with SHA-256 checksums.
- Community files: CONTRIBUTING, Code of Conduct, issue and PR templates, Dependabot, swift-format and EditorConfig.

### Changed
- The island morphs inside a fixed transparent canvas with one spring animation and a notch silhouette with animated shoulders. Content blur-fades in.
- Clicking away no longer cancels a live answer. It keeps streaming in the island and glows when ready.
- Finished `nb` commands appear in the island instead of covering the screen, and never replace an answer you are reading.
- Streamed tokens are published in batches of about 15 per second instead of re-parsing on every token.
- The bill split uses your Mac's currency. UPI wording is shown only for INR.
- Charts default to the first measure column, not labels or years.
- The model request budget is now 10 minutes, so slow local models can finish. Provider error messages are shown with hints such as "Is Ollama running?".

### Fixed
- **Hover flicker on the notch.** Window resizes rebuilt tracking areas and caused an enter/exit loop.
- The island was stuck on "Running" after Ctrl-C, SIGTERM or SIGPIPE in `nb`. Signals are now forwarded to the child's process group.
- Bridge output was silently dropped. macOS caps AF_UNIX datagrams at 2 KB, and multi-byte characters were split across chunks.
- A second app instance silently took over the command bridge.
- Alerts and file pickers opened underneath the panel.
- Keyboard focus stayed in the collapsed panel.
- Esc closed the panel during IME composition.
- The island followed the pointer between displays.
- Overlapping permission prompts permanently denied the second one.
- Driving-direction consent now applies per destination, not per feature.
- Field values from local-only tools (calendar, location, files) could be sent back to the model.
- The clipboard could receive hidden multi-line or shell-like text from a model without a preview.
- Offline timers: "90 seconds", "1.5 min" and "1h 30m" now parse.
- Bill totals: "grand total" and "amount due" now win over tax and item lines, amounts on the next OCR line are read, and `1.234,56` and `Rs.` parse.
- CSV: a stray quote inside a field (`55" TV`) swallowed the rest of the file.
- Test summaries: the per-file lines before the summary confused the parser, host:port strings became "Open file" buttons, and XCTest and mocha summaries are now read.
- Back restored a stale copy of a pinned answer. New question kept the old form state.
- `http://[::1]` was rejected as a loopback endpoint.
- The CLI installer failed on stock Apple silicon Macs. It now falls back to `~/.local/bin` and refuses disk-image paths.
- The first Mac status reading always said "Offline".

## [0.2.0] - 2026-12-13

- First public preview: notch panel, offline examples, live models, pins, file extraction and the `nb` bridge.

[Unreleased]: https://github.com/alphasafal/notchburn/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/alphasafal/notchburn/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/alphasafal/notchburn/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/alphasafal/notchburn/releases/tag/v0.2.0
