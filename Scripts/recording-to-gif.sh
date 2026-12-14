#!/bin/bash
# Turns a screen recording into a README GIF and a share-ready MP4 (needs ffmpeg: brew install ffmpeg).
#
#   bash Scripts/recording-to-gif.sh ~/Desktop/Screen\ Recording.mov            # whole clip
#   bash Scripts/recording-to-gif.sh recording.mov 12 9                         # from 0:12, 9 s long
#   CROP=top bash Scripts/recording-to-gif.sh recording.mov 12 9                # keep the top of the screen
#
# Writes docs/media/notchburn-real.gif (under ~8 MB, 900 px wide) and
# docs/media/notchburn-real.mp4 (H.264, 1080p, fits X's upload limits).
set -euo pipefail
input="${1:?Usage: recording-to-gif.sh <recording.mov> [start-seconds] [duration-seconds]}"
start="${2:-0}"
duration="${3:-}"
out="$(cd "$(dirname "$0")/.." && pwd)/docs/media"
mkdir -p "$out"
command -v ffmpeg >/dev/null || { echo "Install ffmpeg first: brew install ffmpeg"; exit 1; }
range=(-ss "$start")
[ -n "$duration" ] && range+=(-t "$duration")
# CROP=top keeps the top 45% of the frame, where the notch is: much more readable in a README.
crop=""
[ "${CROP:-}" = "top" ] && crop="crop=iw:ih*0.45:0:0,"

ffmpeg -nostdin -loglevel error -y "${range[@]}" -i "$input" \
  -vf "${crop}fps=15,scale=900:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff:max_colors=200[p];[b][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle" \
  -loop 0 "$out/notchburn-real.gif"

ffmpeg -nostdin -loglevel error -y "${range[@]}" -i "$input" \
  -vf "${crop}scale='min(1920,iw)':-2:flags=lanczos,fps=30,format=yuv420p" \
  -c:v libx264 -preset slow -crf 21 -c:a aac -b:a 128k -movflags +faststart "$out/notchburn-real.mp4"

size=$(du -m "$out/notchburn-real.gif" | cut -f1)
ls -lh "$out"/notchburn-real.*
if [ "$size" -gt 9 ]; then
  echo "⚠︎  The GIF is ${size} MB. GitHub shows it, but it loads slowly. Try a shorter clip or CROP=top."
fi
echo "Add to README:  <img src=\"docs/media/notchburn-real.gif\" width=\"760\" alt=\"Notchburn demo\">"
