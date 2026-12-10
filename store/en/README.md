# Pinpoint Play screenshots, English: experiment variant (Dec 2026)

Variant B for the Play store listing experiment started on 10 Dec 2026: the es-419 layout
(privacy first, larger phone) in English, against the live feature-led set
(`play_store_screenshots/`).

- `screenshot-en.html?n=1..6` → `screenshot-en-0N-*-1080x1920.png` (copy in the `SHOTS` table)
- `caps/`: real A24 captures (light theme, `PINPOINT_SEED_LOCALE=en` demo data, guest), status bar and
  Samsung edge-panel handle painted over, 720px JPG

Render: `bash store/en/render.sh`
