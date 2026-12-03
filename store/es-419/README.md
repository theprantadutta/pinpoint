# Pinpoint Play graphics, Spanish (Latin America, es-419)

- `feature-graphic-es.html` → `feature-graphic-es-1024x500.png` (same layout as `../play-feature-graphic.html`)
- `screenshot-es.html?n=1..6` → `screenshot-es-0N-*-1080x1920.png` (one template; copy and capture per shot are in the `SHOTS` table)
- `caps/`: real A24 captures in Spanish (light theme, demo data), status bar covered, downscaled to 720px JPG

Render all seven from Git Bash:

```bash
bash store/es-419/render.sh
```

Single image by hand:

```bash
"/c/Program Files/Google/Chrome/Application/chrome.exe" --headless=new --disable-gpu --hide-scrollbars \
  --force-device-scale-factor=1 --virtual-time-budget=3000 --window-size=1080,1920 \
  --screenshot="out.png" "file:///G:/Personal/MyProjects/pinpoint/pinpoint/store/es-419/screenshot-es.html?n=3"
```

Fonts load from `../../assets/fonts/google_fonts/` and the brand pin from `../../assets/images/brand/`.
