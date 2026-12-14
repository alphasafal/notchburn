#!/bin/bash
# Assembles docs/media/frames (rendered by `MEDIA_DIR=docs/media swift test --filter
# testRenderMedia`) into the README GIF and an MP4, and compresses the stills.
set -euo pipefail
cd "$(dirname "$0")/../docs/media"
[ -f frames/frames.txt ] || { echo "Render frames first: MEDIA_DIR=docs/media swift test --filter testRenderMedia"; exit 1; }
# A shared 256-colour palette keeps the gradients smooth; 900 px wide stays crisp in the README.
ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i frames/frames.txt \
  -vf "fps=12,scale=900:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a" \
  -loop 0 agent-demo.gif
ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i frames/frames.txt \
  -vf "fps=30,scale=1800:-2:flags=lanczos,format=yuv420p" -c:v libx264 -crf 18 -movflags +faststart agent-demo.mp4
for f in approval-danger approval-edit approval-safe live-activity island-done receipt; do
  ffmpeg -nostdin -loglevel error -y -i "$f.png" -vf "scale=1200:-1:flags=lanczos" -q:v 3 "$f.jpg" && rm "$f.png"
done
ffmpeg -nostdin -loglevel error -y -i share-card.png -vf "scale=1200:-1:flags=lanczos" -q:v 3 share-card.jpg && rm share-card.png
rm -rf frames
ls -lh
