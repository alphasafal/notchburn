# Demo videos: script, recording and launch

There are two videos. Make both.

| | **A. The story** (ready now) | **B. The real thing** (you record it) |
| --- | --- | --- |
| What | 84 s narrated before → after story, plus a 58 s cut | 45–60 s screen recording on your MacBook |
| Built from | The app's real SwiftUI views, rendered offscreen | Your actual notch, cursor and clicks |
| Voice | Siri neural voice (Riya), or your own voice line by line | Your voice, or captions only |
| Use it for | Hackathon submission, README, YouTube, LinkedIn | X / Threads / Reddit posts, the README hero |
| File | [`docs/media/notchburn-story.mp4`](media/notchburn-story.mp4) | `docs/media/notchburn-real.mp4` |

Judges and people on X trust a real recording more than a rendered one, so **post B and submit A + B.**

---

## A. The narrated story

### Rebuild it

```bash
STORY_DIR=docs/video/scenes swift test --filter testRenderStory   # 17 scenes, 2560×1440
bash Scripts/make-story-video.sh                                  # full story, ~84 s
CUT=short bash Scripts/make-story-video.sh                        # 60-second cut
```

The output is `docs/media/notchburn-story.mp4` (1080p, H.264 + AAC, loudness-normalised), a matching `.srt` subtitle file, and a small silent `notchburn-story.gif` for the README.

### The voice

The video is narrated by **Riya**, a Siri neural voice (English, India), through [`Scripts/speak.swift`](../Scripts/speak.swift). The `say` command can't use Siri or Premium voices, so the script calls Apple's speech framework directly. If Riya isn't installed on the Mac building the video, it falls back to Samantha and prints a warning.

To use a different voice:

1. Download one in System Settings → Accessibility → Spoken Content → System voice → Manage Voices. Siri voices and voices marked Premium or Enhanced sound the most human.
2. Find its identifier: `swift Scripts/speak.swift --list`
3. Rebuild: `VOICE=com.apple.siri.natural.Riya bash Scripts/make-story-video.sh` (put your voice's identifier after `VOICE=`). `RATE=0.45` slows it down, `0.55` speeds it up.

**Your own voice:** read each line of the script below into Voice Memos or QuickTime (File → New Audio Recording). Save them as `docs/video/voice/s01.m4a`, `s02.m4a` and so on, then rebuild. Every recorded line replaces the synthetic one, and the scenes re-time to your pace. Use a quiet room, keep the mic about 20 cm away, and leave half a second of silence before and after each line.

### The script

`[[slnc 200]]` is a 200 ms pause for the synthetic voice. When you read the lines yourself, just take a breath there.

| # | On screen | Voiceover | Caption |
| --- | --- | --- | --- |
| s01 | Title: “Would you notice?” | “Your AI coding agent just asked to delete a folder. Would you notice?” | Your AI agent just asked to delete a folder. Would you notice? |
| s02 | **Before:** editor in front, agent's terminal buried behind it | “Today, approvals hide in a terminal you're not even looking at.” | BEFORE · Approvals hide in a terminal you're not watching |
| s03 | **Before:** wall of terminal text, `rm -rf …` and `Proceed? [y/N] y` | “And when you switch back, it's a wall of text. So you skim, and type yes.” | BEFORE · A wall of text… so you type “y” |
| s04 | Title: “Notchburn”, a control room in your notch | “Meet Notchburn. Your MacBook's notch, as a control room for your AI agent.” | Meet Notchburn: a control room in your notch |
| s05 | Live Activity: “Store.swift · 2 steps · 1m 14s” | “While Claude Code works, the notch shows what it's doing, right now.” | Live Activity: what your agent is doing right now |
| s06 | 🔴 Danger card, red glow, **Hold to allow** | “Something risky? The notch drops down and says it in plain English. It glows red, and allowing it takes a press and hold. Deny is one click.” | 🔴 Danger, in plain English · press-and-hold to allow |
| s07 | 🟠 Edit card with a red/green diff | “Code changes come with the exact diff, before you allow them.” | 🟠 See the exact diff before you allow it |
| s08 | 🟢 Safe card, **Always allow** | “Safe things are one click, or always allow, so it stops asking.” | 🟢 Safe is one click · or “Always allow” |
| s09 | Done → OpenUI receipt → share card | “When it's done, you get a receipt, generated with OpenUI. Share it in one click.” | A receipt when it's done, generated with OpenUI |
| s10 | Before and after, side by side | “Before: buried prompts, and blind yeses. After: the right interface, right where you're looking.” | Before vs after |
| s11 | Bill split, CSV chart, focus timer | “It also splits bills, charts spreadsheets, and keeps a focus timer in your notch.” | Also: split bills · chart CSVs · focus timers |
| s12 | Trust stats | “It runs on your Mac, adds about eight milliseconds per step, and never sends your files.” | On-device · ~8 ms per step · never sends your files · click-only approval |
| s13 | End card with the GitHub address | “Notchburn. Free and open source, on GitHub.” | *(end card)* |

To change any line, edit [`docs/video/narration.tsv`](video/narration.tsv) (voice) or [`docs/video/captions.tsv`](video/captions.tsv) (on-screen text) and rebuild. The 60-second cut drops s10, s11 and s12 and speaks about 10% faster.

---

## B. Record the real thing on your Mac

### 1. Set up (5 minutes)

- [ ] Install the latest [release](https://github.com/alphasafal/notchburn/releases/latest) and open Notchburn once.
- [ ] Set up the Claude Code hooks from the README. This is only needed if you also want to show a real Claude Code session; the showcase script doesn't need them.
- [ ] Use a clean desktop and a dark wallpaper. Hide desktop icons with `defaults write com.apple.finder CreateDesktop false; killall Finder` (undo it with `true`).
- [ ] Turn on Focus → Do Not Disturb so no notifications pop up.
- [ ] Quit Slack, Mail and Messages, and close any window that shows private files, names or tokens.
- [ ] Set display scaling to **Default**, not "More Space", so the text is readable.
- [ ] Charge the laptop or plug it in, and turn up the cursor size a little (Accessibility → Display → Pointer).

### 2. Start recording

Press **⌘⇧5**, choose **Record Entire Screen**, then open **Options**:

- **Show Mouse Clicks**: on (viewers see what you click)
- **Microphone**: on if you're narrating live, otherwise off
- **Save to**: Desktop

### 3. Run the director script

Keep a small Terminal window in the bottom-right corner and run:

```bash
curl -fsSL https://raw.githubusercontent.com/alphasafal/notchburn/main/Scripts/demo-showcase.sh -o ~/Downloads/demo-showcase.sh
```

```bash
bash ~/Downloads/demo-showcase.sh
```

It walks you through six scenes and waits for Return before each one. Nothing real gets deleted: the "agent" is simulated through the same hooks Claude Code uses.

| Scene | What happens | What you do | Say (or caption) |
| --- | --- | --- | --- |
| 1 | Hover the notch | Move the cursor onto the notch, pause, move away | “This is my MacBook's notch.” |
| 2 | Live Activity | Hands off. Watch it read, edit `Cart.swift` and build | “While my AI agent works, the notch shows what it's doing.” |
| 3 | 🔴 `rm -rf ~/Projects/old-site` | One quick click on **Hold to allow** (nothing happens), then **Deny** | “It wants to delete a folder. Plain English, red glow. A click isn't enough. Deny.” |
| 4 | 🟠 Edit with a diff | Pause on the diff, click **Allow** | “Code changes show the exact diff first.” |
| 5 | Receipt and share card | Click the glowing notch, scroll the receipt, click **Share card**, paste into an X draft | “And when it's done, a receipt, built with OpenUI.” |
| 6 | Tiny apps | ⌥Space → “25 min focus” → Pin; drag `dinner-bill.pdf` onto the notch → 5 people; drag `sales.csv` → Line | “It also runs focus timers, splits bills and charts spreadsheets.” |

Stop the recording from the menu bar (⏹). Do two or three takes and keep the smoothest one.

### 4. Trim and convert

Trim in QuickTime (⌘T) or with the script. Arguments are the start second and the length:

```bash
bash Scripts/recording-to-gif.sh ~/Desktop/"Screen Recording….mov" 3 45
```

This writes `docs/media/notchburn-real.mp4` (1080p) and `docs/media/notchburn-real.gif`. Add `CROP=top` to keep only the top of the screen, where the notch is; that version is much more readable on a phone and in the README.

Optional extras for B:

- **Phone shot:** a three-second phone video of your cursor touching the notch makes a great opening, because it proves the effect is real hardware.
- **Captions:** X and LinkedIn autoplay muted, so burn in captions or add the `.srt` file when you upload.
- **Music:** if you add music, keep it quiet (around −24 dB) under the voice, and use only royalty-free tracks.

---

## Put the videos in the README

GitHub plays MP4s inline only when they're **uploaded through the github.com editor**. A link to a file in the repository just opens a download or preview page. To get an inline player:

1. On github.com, open `README.md` and click ✏️ **Edit**.
2. **Drag `notchburn-story.mp4` (or `notchburn-real.mp4`) into the editor.** The file must be under 100 MB.
3. GitHub inserts a `https://github.com/user-attachments/assets/…` line. Leave it on its own line where you want the player, for example right under the hero GIF.
4. Commit. The README now has a real video player.

The README already links to the MP4s in `docs/media/` and shows the GIFs, so it works before you do this.

---

## Launch day

The posts are drafted in `LAUNCH.md`. Order:

1. **Upload the videos first:**
   - YouTube (unlisted is fine) for the 84-second story, which gives the submission a link that always plays.
   - X and LinkedIn: upload the MP4 natively, never as a link, because native video gets far more reach.
2. **Submit to the hackathon** with the story video, the repository link, the release link and the real recording.
3. **Post on X** (the main post plus the thread, with the real recording attached), then LinkedIn, then Show HN and r/macapps a few hours apart.
4. **Pin** the X post, add the video to the GitHub release notes, and reply to every comment in the first two hours.

Before you post, check:

- [ ] The competition rules and deadline. Check them again on the day.
- [ ] Every link opens: the repository, the latest release download and the video.
- [ ] Nothing private on screen: file names, email, tokens, notifications.
- [ ] Captions are on and the sound is level.
