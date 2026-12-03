#!/usr/bin/env bash
# Renders the es-419 Play graphics with headless Chrome. Run from Git Bash in any folder.
set -e
CHROME="${CHROME:-/c/Program Files/Google/Chrome/Application/chrome.exe}"
DIR="$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || pwd)"
shoot() { "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
  --virtual-time-budget=3000 --window-size="$1" --screenshot="$DIR/$2" "file:///$DIR/$3" 2>/dev/null; }
shoot 1024,500 feature-graphic-es-1024x500.png feature-graphic-es.html
names=(_ 01-privadas 02-escribe 03-voz 04-listas 05-carpetas 06-privacidad)
for n in 1 2 3 4 5 6; do
  shoot 1080,1920 "screenshot-es-${names[$n]}-1080x1920.png" "screenshot-es.html?n=$n"
done
echo "done"
