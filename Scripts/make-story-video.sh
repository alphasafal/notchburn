#!/bin/bash
# Builds the narrated story video from docs/video:
#   1. STORY_DIR=docs/video/scenes swift test --filter testRenderStory   (renders the scenes)
#   2. bash Scripts/make-story-video.sh                                   (voice + edit)
#
# Voice: the Siri voice Riya (English, India) by default, through Scripts/speak.swift.
#   VOICE=<identifier>   any voice from `swift Scripts/speak.swift --list` (Siri, Premium, Enhanced)
#   VOICE=Samantha       a plain `say` voice name also works
#   RATE                 0…1 for identifiers (default 0.5), words per minute for `say` (default 182)
# If the voice isn't installed on this Mac, it falls back to `say -v Samantha` with a warning.
# More Siri voices: System Settings → Accessibility → Spoken Content → System voice → Manage Voices.
#
# Your own voice: record each line of docs/video/narration.tsv (Voice Memos or QuickTime) and save
# it as docs/video/voice/s01.m4a, s02.m4a, … Any recorded line replaces the synthetic one.
#
# Output: docs/media/notchburn-story.mp4 (1080p, H.264 + AAC), .srt subtitles, and a short
# silent README GIF (docs/media/notchburn-story.gif).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
video="$root/docs/video"
scenes="$video/scenes"
out="$root/docs/media"
voice="${VOICE:-com.apple.siri.natural.Riya}"
if [[ "$voice" == *.*.* ]]; then rate="${RATE:-0.5}"; else rate="${RATE:-182}"; fi
if [ "${CUT:-full}" = "short" ] && [ -z "${RATE:-}" ]; then
  if [[ "$voice" == *.*.* ]]; then rate=0.56; else rate=200; fi
fi
# CUT=short makes a ~60 s version: it skips the side-by-side, tiny-apps and stats scenes, and
# speaks about 10% faster.
cut="${CUT:-full}"
name="notchburn-story"
[ "$cut" = "short" ] && name="notchburn-story-60s"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
command -v ffmpeg >/dev/null || { echo "Install ffmpeg: brew install ffmpeg"; exit 1; }
[ -f "$scenes/s01.png" ] || { echo "Render scenes first: STORY_DIR=docs/video/scenes swift test --filter testRenderStory"; exit 1; }
mkdir -p "$out"

duration() { ffprobe -v error -show_entries format=duration -of csv=p=0 "$1"; }
shopt -s nullglob
srt_time() { /usr/bin/python3 -c "import sys;t=float(sys.argv[1]);h=int(t//3600);m=int(t%3600//60);s=t%60;print(f'{h:02}:{m:02}:{int(s):02},{int(round((s-int(s))*1000)):03}'.replace(',1000',',999'))" "$1"; }

clock=0
index=0
: > "$work/segments.txt"
: > "$work/audio.txt"
: > "$out/$name.srt"
while IFS=$'\t' read -r id text; do
  [ -n "$id" ] || continue
  if [ "$cut" = "short" ] && { [ "$id" = "s10" ] || [ "$id" = "s11" ] || [ "$id" = "s12" ]; }; then continue; fi
  index=$((index + 1))
  # 1. Voice: a human recording if there is one, else text-to-speech.
  recorded=""
  for f in "$video/voice/$id".{m4a,wav,aiff,mp3}; do [ -f "$f" ] && recorded="$f" && break; done
  if [ -n "$recorded" ]; then
    ffmpeg -nostdin -loglevel error -y -i "$recorded" -ar 48000 -ac 2 "$work/$id.wav"
  else
    if [[ "$voice" == *.*.* ]] && swift "$root/Scripts/speak.swift" "$voice" "$work/$id.caf" "$text" "$rate" < /dev/null; then
      ffmpeg -nostdin -loglevel error -y -i "$work/$id.caf" -ar 48000 -ac 2 "$work/$id.wav"
    else
      [[ "$voice" == *.*.* ]] && echo "  ⚠︎ $voice isn't available here; using Samantha" >&2 && voice=Samantha && rate=182
      say -v "$voice" -r "$rate" -o "$work/$id.aiff" "$text" < /dev/null
      ffmpeg -nostdin -loglevel error -y -i "$work/$id.aiff" -ar 48000 -ac 2 "$work/$id.wav"
    fi
  fi
  speech=$(duration "$work/$id.wav")
  # 2. Scene length: the line plus a breath (longer on the first and last scenes).
  pad=0.55
  [ "$id" = "s01" ] && pad=1.0
  [ "$id" = "s06" ] && pad=1.0
  [ "$id" = "s13" ] && pad=2.2
  total=$(/usr/bin/python3 -c "print(round(max(2.6, $speech + 0.3 + $pad), 2))")
  ffmpeg -nostdin -loglevel error -y -i "$work/$id.wav" -af "adelay=300|300,apad" -t "$total" -ar 48000 -ac 2 "$work/a$index.wav"
  echo "file 'a$index.wav'" >> "$work/audio.txt"
  # 3. Picture: each still gets an equal share, with a slow push-in; fades at scene edges.
  stills=()
  for f in "$scenes/$id.png" "$scenes/$id"[a-z].png; do [ -f "$f" ] && stills+=("$f"); done
  n=${#stills[@]}
  for k in "${!stills[@]}"; do
    part=$(/usr/bin/python3 -c "print(round($total / $n, 3))")
    frames=$(/usr/bin/python3 -c "print(int(round($part * 30)))")
    fade=""
    [ "$k" -eq 0 ] && fade=",fade=t=in:st=0:d=0.3"
    [ "$k" -eq $((n - 1)) ] && fade="$fade,fade=t=out:st=$(/usr/bin/python3 -c "print(round($part - 0.3, 3))"):d=0.3"
    ffmpeg -nostdin -loglevel error -y -loop 1 -framerate 30 -t "$part" -i "${stills[$k]}" \
      -vf "scale=3840:2160:flags=lanczos,zoompan=z='1+0.035*on/$frames':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=1:s=1920x1080:fps=30${fade},format=yuv420p" \
      -frames:v "$frames" -c:v libx264 -preset medium -crf 23 -tune stillimage -r 30 "$work/v${index}_$k.mp4"
    echo "file 'v${index}_$k.mp4'" >> "$work/segments.txt"
  done
  # 4. Subtitles, without the speech-timing tags.
  clean=$(printf '%s' "$text" | sed -E 's/\[\[[^]]*\]\]//g; s/  +/ /g; s/A I/AI/g; s/Open U I/OpenUI/g')
  start=$(/usr/bin/python3 -c "print($clock + 0.3)")
  end=$(/usr/bin/python3 -c "print($clock + 0.3 + $speech)")
  printf '%s\n%s --> %s\n%s\n\n' "$index" "$(srt_time "$start")" "$(srt_time "$end")" "$clean" >> "$out/$name.srt"
  clock=$(/usr/bin/python3 -c "print($clock + $total)")
  printf '  %s  %5.1fs  %s\n' "$id" "$total" "$([ -n "$recorded" ] && echo "your voice" || echo "$voice")"
done < "$video/narration.tsv"

(cd "$work" && ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i segments.txt -c copy video.mp4 \
  && ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i audio.txt -c:a pcm_s16le audio.wav)
# Gentle loudness normalisation so it sounds right on phones and laptops.
ffmpeg -nostdin -loglevel error -y -i "$work/video.mp4" -i "$work/audio.wav" \
  -af "loudnorm=I=-16:TP=-1.5:LRA=11" -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart \
  "$out/$name.mp4"
# A small, silent README GIF from the stills: before → after.
if [ "$cut" = "full" ]; then
  : > "$work/gif.txt"
  for f in s02 s03 s04 s05b s06 s07 s08 s09b s10; do
    printf "file '%s'\nduration 2.2\n" "$scenes/$f.png" >> "$work/gif.txt"
  done
  printf "file '%s'\n" "$scenes/s10.png" >> "$work/gif.txt"
  ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i "$work/gif.txt" \
    -vf "fps=5,scale=760:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=sierra2_4a" \
    -loop 0 "$out/notchburn-story.gif"
fi
echo
ls -lh "$out/$name".* "$out"/notchburn-story.gif 2>/dev/null || true
printf 'Total length: %.1f s\n' "$clock"
