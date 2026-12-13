# Notchburn 0.2.0

![Local focus timer streaming into the native panel and shrinking into a pin](docs/Demo.gif)

Ask a question, drop a file or run a command and get an interactive SwiftUI panel at the top of your Mac.

## What changed

The question field stays at the top while the answer grows. The composer uses the system glass material on macOS 26 and later with a solid fallback for earlier versions and Reduce Transparency. Reduce Motion turns off panel resizing animations and digit transitions. The panel stays within 420 points.

- Use **⌘N** to start a question or **⌘,** for settings while the panel is active. **⌘Q** quits the app.
- Pause, resume and restart a focus timer. Paused time survives pin restoration. Click **Pin to notch** and confirm to keep it after closing the panel.
- Select a bar or line point to keep the value in view. Click **Show total** to return to the sum of the displayed values. The chart reads up to 500 rows.
- Adjust a bill with the slider or use the plus and minus buttons to change one person at a time.

## Open it

If an earlier copy is running, choose **Quit Notchburn** from its flame menu before opening this version.

Open the supplied disk image, drag Notchburn into Applications and launch it. The ZIP contains the same app. This preview is ad-hoc signed for Apple silicon, with a macOS 14 deployment target. If macOS blocks the first launch, check the source and signature first. For a build you trust, try opening it from Finder or use **System Settings → Privacy & Security → Open Anyway** if offered. Leave system-wide security controls enabled.

Press **Option–Space** or click the flame in the menu bar. No credentials are needed for local examples. Try a focus timer and pin it. The left side cycles pins and the right side opens the selected one. Escape cancels and collapses. Command–[ returns to the prior answer. Click + for a fresh turn. The flame menu provides settings, pin selection and Quit.

## Three commands from the source folder

Use Xcode 27 with Swift 6.4 and an internet connection for package resolution. The first build fetches OpenUI 1.3.0 and SwiftSyntax. Review the upstream macros before enabling them in Xcode.

```sh
swift test
bash Scripts/package.sh
open dist/Notchburn.dmg
```

## Try the workflows

- Drop a text PDF with a line such as “Grand Total ₹2,460”. Choose **Open locally**, verify the total, move the people slider and copy the split. The calculator assumes INR. It never transfers money.
- Drop a CSV or TSV with headers and numeric columns. Choose a measure and switch between bars and a line. The first column supplies labels. A numeric first column can also be plotted.
- For live questions, choose **Settings** and save a compatible base URL, model ID and key. The base URL includes the version path, usually `/v1`. A running local Ollama server can be used without a key. Choose a model already available there. Output quality depends on the model following the component schema. The five examples use authored, timed programs.
- Choose **Install command-line tool** after moving the app. It creates a symlink only if your account can write to the destination and the path is unused. For a user-only alternative, run the following and ensure `~/.local/bin` is on your PATH.

```sh
mkdir -p "$HOME/.local/bin"
ln -s /Applications/Notchburn.app/Contents/Helpers/nb "$HOME/.local/bin/nb"
nb npm test
```

The wrapper preserves stdout, stderr and exit status. Use it for noninteractive commands. TTY-sensitive programs can behave differently with piped output. Only the newest concurrent run is shown. The bridge parses common test summaries and file locations heuristically.

### Sample files

Try [the sample bill](docs/dinner-bill.pdf) and [weekly sales](docs/sales.csv). These are local examples. In a timed local run, the first countdown appeared about 0.24 seconds after the first chunk.

![Split a bill](docs/Bill.png)

![Plot a column](docs/Chart.png)

## How it works

```mermaid
flowchart TD
  A[Notch panel] --> Q[Question]
  A --> D[Drop and review]
  D --> L[Local program]
  D --> M[Selected model]
  Q --> M
  C[nb terminal bridge] --> L
  M --> R[OpenUI Lang runtime]
  L --> R
  R --> V[SwiftUI controls]
  V --> P[Compact pin]
  V --> X[Confirmed Mac action]
```

OpenUI owns parsing, state bindings, actions and query intervals. The app supplies SwiftUI views and read-only providers. A visible pin with queries keeps its renderer mounted. Other pins restore their state when selected. Wake rebuilds the current view. Time targets use absolute timestamps so the countdown catches up after sleep. The panel uses screen insets and a fallback pill. Full-screen suppression uses the visible screen frame as a heuristic.

## Development

For a component change, rebuild the executable, install `@openuidev/lang-core@1.3.0` in a development environment and run `swift run Notchburn --export-spec | node Scripts/prompt.mjs`. Review changes to the generated Swift constant. The app has no Node dependency at runtime.

Read [Privacy](PRIVACY.md), [Security](SECURITY.md), [verification notes](VERIFICATION.md) and [next steps](ROADMAP.md). MIT licensed. The bundled runtime has its own [MIT notice](Resources/OpenUI-LICENSE.txt).
