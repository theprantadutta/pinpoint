#!/usr/bin/env bash
# Renders the English (experiment variant) Play screenshots with headless Chrome. Run from Git Bash in any folder.
set -e
CHROME="${CHROME:-/c/Program Files/Google/Chrome/Application/chrome.exe}"
DIR="$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || pwd)"
shoot() { "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
  --virtual-time-budget=3000 --window-size="$1" --screenshot="$DIR/$2" "file:///$DIR/$3" 2>/dev/null; }
names=(_ 01-private 02-write 03-voice 04-lists 05-folders 06-lock)
for n in 1 2 3 4 5 6; do
  shoot 1080,1920 "screenshot-en-${names[$n]}-1080x1920.png" "screenshot-en.html?n=$n"
done
echo "done"
