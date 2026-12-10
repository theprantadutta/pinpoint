# iOS, macOS and App Store Connect handoff (as of 4.4.2+49, 3 Dec 2026)

Everything from 4.2.2 to 4.4.2 was built and tested on Windows with Android phones (A24, Tab A9).
**None of it has run on iOS or macOS.** Work top to bottom on a Mac and tick items as they land.
This file replaces `ios-mac-checklist-4.3.0.md`; that file's items are folded in below.

Rules that still apply on the Mac:
- **Submitting:** never submit to the App Store yourself. "Add for Review" only queues; the owner sends it.
- **Commits:** no "Co-Authored-By", and no mention of Claude, Anthropic or the model in messages.
- **Offline:** don't break offline. Never ship a change that could lose a note or replace a key.
- **Store screenshots:** light theme only. Change them only when the owner asks.
- **Project guide:** `CLAUDE.md` is identical in `pinpoint/` and `pinpoint-backend/`. Edit both.

## 0. Setup

```sh
git pull origin master            # app repo; backend needs nothing for iOS
flutter pub get
cd ios && pod install --repo-update && cd ..
flutter test                      # 586 passed on Windows
flutter analyze                   # 2 infos expected: getToken, onTokenRefresh
xcrun simctl list devices available
flutter run -d <simulator> --dart-define=API_BASE_URL=<API_BASE_URL_PROD from .env, without /api>
```

`.env` and `lib/firebase_options.dart` are gitignored. Copy them from the owner's machine or regenerate
them; don't commit them. Run `dart run build_runner build` if Drift code is missing.

The simulator can't do real push or real App Store purchases. Purchases can use `ios/Products.storekit`;
push and the real purchase flow need a physical iPhone.

## 1. Does it build and run? (highest risk)

- [ ] `flutter build ios --simulator --no-codesign` succeeds.
- [ ] `flutter build ipa` succeeds with the release certificate.
- [ ] The app launches without a crash. Notes on versions:
  - **Flutter 3.50 + material_ui migration (4.3.x):** the app imports `package:material_ui`. A crash saying "No MaterialLocalizations found" from a `package:material_ui` frame means a delegate list is wrong (see CLAUDE.md, global notes).
  - **Firebase majors:** `firebase_core` 5, `firebase_auth` 7, `firebase_messaging` 17, `firebase_crashlytics` 6, `firebase_analytics` 13, which means Firebase iOS SDK 13. The iOS deployment target is 15.0.
- [ ] The Crashlytics dSYM upload still runs in the Xcode build phase.
- [ ] **Purchases** (`flutter_inapp_purchase` 11):
  - The paywall shows prices: $1.99/month, $14.99/year, $34.99 lifetime. Latin America has lower local prices, set by the owner.
  - The trial length comes from StoreKit (`iosConfiguredTrialDays`, `isEligibleForIntroOfferIOS`); never hardcode it.
  - On a real iPhone, make one sandbox purchase and one restore.
- [ ] **Push:** a reminder arrives on a real iPhone. `firebase_notification_service.dart` still uses `getToken` / `onTokenRefresh`. They're deprecated but work; moving to `register()` was skipped on purpose.

## 2. Check these on iOS (from 4.2.2 to 4.4.2)

Use a fresh simulator for the first-run items; nothing needs wiping.

| Version | Change | What to do | Expected |
|---|---|---|---|
| 4.2.2 | Paste | Long note, long-press, Copy, Paste | No error; the caret stays visible |
| 4.2.2 | Toolbar | Type past the keyboard | Current line stays above the floating toolbar |
| 4.3.0 | Guest mode | Fresh install | Works with no account; notes save; no API calls |
| 4.3.0 | Shortcuts | Long-press the app icon | New note / Checklist / Voice open, cold and warm. iOS shows default icons |
| 4.3.0 | Guest to account | Write as a guest, then sign in (Apple too) to a **new** account and to an **existing** one | Notes stay and sync. Only unit tests cover the new-account case |
| 4.4.0 | Write first | Fresh install, tap **Get started** | Consent line under the buttons, then straight into a blank note as a guest. **Log in** goes to sign-in |
| 4.4.0 | Legal links | Tap "Terms" / "Privacy Policy" on onboarding | The view-only reader opens on the right tab, and Back returns to onboarding |
| 4.4.0 | Session expiry | Fresh install, first tap anywhere | Does **not** jump to the sign-in screen |
| Dec 2026 | Prompts | 2nd note saved, back home | **No** notification sheet any more (moved to Settings). Settings > General > Notifications while off asks the system once, then opens iOS Settings |
| 4.4.0 | Review prompt | 5+ notes, 3+ days | StoreKit review request after a save, never from a button |
| 4.4.1 | **Back = save** | Type, then **swipe back immediately** (iOS edge swipe) | Note is saved. **Done 3 Dec (4.4.2+50):** `canPop: false` had disabled the swipe on iOS; iOS now pops and `dispose` saves. Checked on the simulator |
| 4.4.1 | No empty notes | Open a new note, tap the page, wait, leave | No "Empty note" card, and no "Edited" date before typing |
| 4.4.1 | Voice playback | Play a voice note | Plays. A broken file shows "Couldn't play this recording", no crash |
| 4.4.2 | Tour then prompts | Fresh install, first note | The tour shows alone; no sheet on top of it |
| Dec 2026 | Widget | Settings on iOS | **No** "Add home screen widget" row on iOS (no widget there yet), and no widget sheet after a note |
| Dec 2026 | Nudge | Settings > General | "Come-back reminder" is **off** by default. Switching it on (asks for notifications if needed) → one local notification at 10:00 two days after the last app open |
| 4.4.2 | Reminder from a note | ••• menu on a text or checklist note | "Set a reminder" saves the note and opens the reminder editor |
| 4.4.2 | Default folder | Fresh install | Exactly one folder, named in the device language ("Notas" in es). Existing users keep their 5 |
| all | RTL | Switch the app to Arabic or Persian (Settings → Language) | Layout mirrors; the consent-line links still work |

**Analytics check:** run with `-FIRDebugEnabled` and watch Firebase DebugView. You should see:
- `onboarding_choice`, `guest_started{source}`, `first_note_created` and `second_note_created`;
- `widget_offer_result{unsupported}` and `app_return{day_bucket}`;
- `notification_prompt_shown` and `notification_permission_result{outcome,granted}`;
- sync events with correct `reason` codes;
- real screen names, never `FlutterViewController`.

Every event is described in `docs/analytics-events.md`.

## 3. Not built for iOS yet (Android-only today)

- [ ] **Home screen widget** (Android: `QuickCaptureWidget.kt`, pin offer in `lib/components/shared/widget_offer.dart`).
  - iOS needs a WidgetKit extension: three buttons (note, checklist, voice) that deep-link into `CaptureInbox`. It must show no note text, because that would sit outside the encrypted database.
  - iOS has no pin API, so for an iOS offer, replace "Add widget" with short instructions.
- [ ] **Share to Pinpoint.**
  - Needs a Share Extension target and an App Group; follow the iOS section of the `receive_sharing_intent` README.
  - Then remove the Android-only early return in `CaptureInbox.start` (`lib/services/capture/capture_inbox.dart`).
  - Make sure a share survives a killed app. Android needed a fix for exactly that; see `MainActivity.kt`.

## 4. macOS

- A `macos/` Flutter target exists (deployment target 10.14), but nothing shows that it was ever shipped or tested in the redesign era. Firebase iOS/macOS SDK 13 needs a newer target, so expect to raise it.
- First try `flutter build macos`. If it isn't a product goal, tell the owner instead of fixing it. Don't put effort here without asking.

## 5. App Store Connect (the owner submits)

Prepare everything, then stop at "Add for Review".

- [ ] **New version:** 4.4.2, build 49 or the next number. iOS still has 4.2.0 queued from 1 Nov waiting for a build; check what is live first.
- [ ] **Name and subtitle, matching the new Play positioning:**
  - en-US: name "Pinpoint: Secure Notes & Voice" (30 characters). Subtitle (30 max), for example "Private notes, works offline".
  - es-MX: name "Pinpoint: Notas privadas y voz". Subtitle, for example "Notas privadas y sin conexión".
  - Add Spanish (Mexico) if it isn't there yet. Most users are in Latin America.
- [ ] **Description:**
  - English: `docs/store-listing-4.3.0.md`.
  - Spanish: the es-419 Play text, saved in Play Console (privacy-first, then voice).
  - Leave out sharing and the widget until section 3 ships on iOS. Never say "we can't read your notes" except for zero-knowledge mode (see CLAUDE.md, Encryption).
- [ ] **Screenshots, light theme only:**
  - Spanish 9:16 shots already exist in `store/es-419/` (1080×1920). App Store needs 6.9" (1320×2868) and 6.5" (1284×2778) sizes.
  - To make them, re-render from `store/es-419/screenshot-es.html` at those sizes (see that folder's README), or capture on an iPhone simulator.
  - Seed demo data with `--dart-define=PINPOINT_SEED_DEMO=true --dart-define=PINPOINT_SEED_LOCALE=es` on a fresh install. The app language is in Settings → Language; set the theme to Light first.
- [ ] **Age rating:** answer as on Play's new questionnaire (3 Dec): no user-to-user interaction or sharing, no web content, has in-app purchases. Expected 4+.
- [ ] **Privacy labels, still open since 1 Nov:**
  - Analytics are linked to the account when signed in.
  - Audio (voice notes) and photos (attachments) are user content, encrypted.
  - Purchases.
- [ ] **Release notes, all locales.** Use the 4.4.2 Play notes (en, es, pt-BR, it, fr, th, bn, ar, fa): habit features, reminders from any note, one localized folder. Drop the widget line for iOS.
- [ ] **App Review notes:** explain guest mode (no account needed), and give a demo account if Apple asks for sign-in.

## 6. Android items that still need a person

- Reboot and timezone-change reminder checks (1 Nov review, Phase 3).
- Leave a purchase or a Google sign-in halfway, return from the icon, and confirm it isn't cancelled (`singleTask`).

## Context worth knowing

- **Audit, 3 Dec:**
  - Store page converted at 15–20%, against a ~50% median for similar apps.
  - D1 retention 7% and D30 4%. Users with 2+ notes keep about 10× more at D30.
  - No paying users yet.
  - Most users are in Argentina, Chile, Mexico and Colombia; about 95% are on Android.
- **Decision point:** mid-January 2027, store conversion above 30% and D7 above 15% for users with 2+ notes. Otherwise the app goes into maintenance mode. See CLAUDE.md, retention plan, item 11.
