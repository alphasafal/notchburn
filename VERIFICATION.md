# Verification for 0.2.0

Built for arm64 with Swift 6.4.2 and the macOS 27.3 SDK on December 13, 2026. The included manifest pins OpenUI 1.3.0. Direct SwiftPM network resolution was unavailable during this build. Local compilation used the official tagged sources, the Xcode toolchain SwiftSyntax libraries and a locally loaded compiler macro library. The parser and SwiftUI runtime came from upstream. The system instructions were generated from the exported component spec using the upstream prompt generator.

## Tested

- Opened the packaged app on the Mac desktop. The first panel displayed five examples. In the split calculator the ₹2,460 total gave ₹615 each for four, then ₹492 for five. The focus timer streamed in, paused at 24:56, resumed and restarted at 25:00. Switched between bar and line charts. In the final build, selecting Saturday showed 6,340 and Show total restored 29,140. Command–N returned to Quick starts and Command–Q closed the test build.
- Verified timer pin state with an in-memory encode, decode and remount test, plus deterministic resume, restart and expiry checks. The previous build was also tested through the desktop pin and unpin confirmation dialogs.
- Ran 68 checks with a standalone Swift harness. These covered cutout sizing, endpoint handling, SSE content, a generated text PDF and CSV, traversal and symlink rejection, packet checks, command parsing, pin round-tripping, a refresh declaration, partial program parsing with four chunk sizes and malformed input. Also tested chart selection at the edges and for sparse data, plus dimensions on a tall cutout.
- Rendered seven AppKit snapshots. Timed the first countdown mount at approximately 0.24 s from the first local chunk on one run. This excludes provider latency. The animated README preview uses real offscreen views and scripted mode changes.
- Verified the extracted app and bundled helper signatures with codesign. Verified the disk image checksum with hdiutil. The Swift package test sources passed type checking against the compiled module. Prior bridge checks verified a mode 0600 socket and preservation of sample output and a nonzero exit code.

## Still to verify

The restricted command runner could not connect to the desktop socket. Test the full nb flow and editor jump from Terminal. No API key was supplied. Live providers, location, private calendar and reminders, OCR, wake, actual restart, keyboard shortcuts, external displays, accessibility, energy use, frame rate pointer hover without a click and a clean installation still need manual checks. The panel shortcuts above were tested. The global shortcut was inconclusive in automation. The hosted workflow was not run. The preview uses ad-hoc signing and has no Apple notarization.

## Manual check

1. Under the flame menu, select New question. Try “10 minute timer”. Pin it and relaunch the app. Verify the remaining time against the clock.
2. Drop the included dinner-bill.pdf and sales.csv in separate turns. Check the text before choosing local processing. Try five diners and both chart styles.
3. Run nb with a test command that reports a relative file and line number. Confirm the source jump. Reject a second action to check cancellation.
4. Connect a model you trust and try a weather request. Verify consent, cancellation and the error shown for a rejected key.
