# Analytics events

Events go through `AnalyticsFacade` (`lib/services/analytics/`) to Firebase (release builds) and the
debug logger. Parameters are closed sets of codes, never note content, queries, tokens or error text;
see `analytics_client.dart`. Booleans are sent as the strings
`'true'` / `'false'`, since Firebase accepts only strings and numbers. `test/analytics_wire_shape_test.dart` pins names and parameter keys.

## First run

The write-first first run (Nov 2026): one onboarding page whose two buttons sit above "By continuing
you agree to the Terms and Privacy Policy". **Get started** agrees, starts guest mode and opens a
blank note; **Log in** agrees and opens the sign-in screen. There is no terms checkbox screen any
more. Code: `lib/screens/onboarding_screen.dart`, `lib/services/first_run.dart`.

Funnel, in order:

| Event | Parameters | Meaning |
| --- | --- | --- |
| `first_open` | (Firebase automatic) | App opened for the first time after install. |
| `onboarding_choice` | `choice`: `get_started` \| `log_in` | An onboarding button was tapped. Fires before anything else in the flow. |
| `onboarding_complete` | none | Onboarding finished for the first time on this install. Not repeated for an older install sent back to the page because it never agreed to the terms. |
| `terms_accepted` | `method`: `inline` | Agreement recorded by tapping either onboarding button under the consent line. (Before Nov 2026 it came from the checkbox screen and had no parameter.) |
| `guest_started` | `source`: `onboarding` \| `auth_screen` | Guest mode began, from Get started or from "Continue without account" on the sign-in screen. |
| `first_note_created` | `note_type` | The first note saved after onboarding (armed by onboarding, reported once). |
| `guest_converted` | `method`: `google` \| `apple` \| `email`; `entry`: see below | Someone who was a guest signed in or signed up. Fires once, right after the backend accepts the sign-in (also for zero-knowledge accounts that go on to the unlock screen). Not fired for account-linking flows. |
| `sign_up` / `login` | `method` | Existing auth events, fired for every sign-in, guest or not. |

`guest_converted` `entry` (where the sign-in screen was opened from, carried as `/auth?from=…`;
`AuthEntry` in `analytics_client.dart`):

- `home_banner`: the guest banner on the home screen
- `paywall`: "Sign in to buy" on the subscription screen
- `settings`: the sign-in card at the top of Settings
- `backup_screen`: the signed-out Backups screen
- `onboarding_log_in`: onboarding's Log in. That person is not a guest, so `guest_converted` does
  not fire for them; the value exists so every route into sign-in is named
- `other`: anything else, including an unknown value

The sync screen has no sign-in entry point today; add a value to `AuthEntry` if one is added.

User property:

- `first_run_flow` = `write_first`: set when someone goes through this onboarding (either button).
  Installs from before Nov 2026 never have it, so cohorts can be compared.

## Notifications and rating

Added Nov 2026 (4.3.x), when the notification ask moved from the first visit
home to after the second note, and the review prompt moved from cold start to
after a saved note.

**Changed Dec 2026 (after 4.4.2): nothing asks for notifications after a note
any more.** The sheet got 0 opt-ins in 9 showings in its first week. The
notification events now come only from Settings (the Notifications row and the
come-back reminder switch), told apart by `trigger`. Data before the change
(`trigger=note_saved`, outcomes `not_now`/`dismissed`) is the old sheet.

| Event | Parameters | When |
| --- | --- | --- |
| `notification_prompt_shown` | `attempt`: `first` \| `reask`; `trigger`: `settings` \| `settings_nudge` (before Dec 2026: `note_saved`) | Settings is about to turn notifications on: `settings` is a tap on the Notifications row while they are off, `settings_nudge` is switching on the come-back reminder while they are off. `reask` means the system was asked before (by a reminder, Settings or the old sheet). Before Dec 2026 this was the sheet after the second note. |
| `notification_permission_result` | `outcome`: `enabled` \| `system_settings` (before Dec 2026 also `not_now` \| `dismissed`); `granted`: `true` \| `false` | Follows `notification_prompt_shown`. `enabled`: the system dialog was requested and `granted` is its answer. `system_settings`: the system would not ask again (permission permanently denied, or already refused on this visit to Settings), so the app's system settings page opened; `granted` is `false`. The old sheet's `not_now` (button) and `dismissed` (drag or tap outside) no longer occur. |
| `reminder_permission_requested` | `granted`: `true` \| `false` | Picking a reminder time found notifications off and asked the system. Not sent when notifications are already on. |
| `review_prompt_requested` | `notes_bucket`: `5-9` \| `10-24` \| `25+` | The review gate passed (5+ notes, 3+ days since first use, 90 days since the last request) and `requestReview()` was called. The OS may still show nothing. |
| `nudge_scheduled` | `trigger`: `settings` | The come-back reminder (one local notification at 10:00 two days after the last app open, no note content) was switched on in Settings, with notifications allowed. **Off by default**, and Settings is the only place to turn it on (Dec 2026). While on it moves two days out on every app start; those reschedules are not reported. Before Dec 2026 (no parameter) it came from the notification sheet's switch, which 4.4.2 had on by default. |

Useful funnel: `notification_prompt_shown{trigger=settings}` →
`notification_permission_result{outcome=enabled, granted=true}`.

## Early retention

Added Dec 2026, to get new people to a second note and back on day 3. Accounts with 2+ notes
keep 13.8% at D30 against 1.4% with none, so the second note is the habit line.

| Event | Parameters | When |
| --- | --- | --- |
| `widget_offer_shown` | `trigger`: `settings` | "Add home screen widget" was tapped in Settings (Android only). **Changed Dec 2026:** before, with no parameter, it was the one-time sheet shown right after the first note, which was dismissed 11 times out of 11 in its first week and is gone. Code: `lib/components/shared/widget_offer.dart`. |
| `widget_offer_result` | `outcome`: `added` \| `dismissed` \| `unsupported` | How it ended. `added`: a new quick-capture widget is on the home screen after the launcher's dialog closed (widget count went up). `dismissed`: the launcher dialog closed without adding (before Dec 2026 also the sheet's "Not now", drag or tap outside). `unsupported`: the launcher cannot pin from the app (Android < 8, a launcher without pinning, or it refused the request); Settings then explains how to add the widget by hand. Always follows a `widget_offer_shown` since Dec 2026. |
| `second_note_created` | `hours_since_first_bucket`: `0-1` \| `1-24` \| `24-48` \| `48+` | The second new note after onboarding. Same cohort as `first_note_created` (armed by onboarding, reported once); the bucket is the time since the first note. |
| `app_return` | `day_bucket`: `d1` \| `d2-3` \| `d4-7` \| `d8-30` | The first app open (cold start or back to the foreground on the home shell) in each window of calendar days since first use; at most once per bucket, none on day 0 or after day 30. First use is `review_first_use_ms` (set when the home shell first starts, kept across sign-out), so installs from before 4.4.0 count from their first 4.4.x start. Code: `lib/services/analytics/app_return_event.dart`. |

After a saved note the only prompt is the review prompt (5+ notes). The widget and notifications
are in Settings only since Dec 2026. Funnel: `first_note_created` → `second_note_created` →
`app_return{day_bucket=d2-3}`.

## Sync

| Event | Parameters | When |
| --- | --- | --- |
| `sync_started` | none | `SyncManager` began a sync (note save, reconnect, sign-in, sync screen). |
| `sync_completed` | none | The sync succeeded. |
| `sync_failed` | `reason`: see below | The sync failed, or the account key was not ready. |

`reason` comes from `syncFailureReasons` in `lib/sync/sync_failure_reason.dart`, classified from
the error's type and HTTP status, never from its text when an error object exists:

- `offline`: no route to the server (no network, DNS failure, connection refused or dropped)
- `timeout`: connecting, sending or waiting for the answer took too long
- `unauthorized`: 401
- `limit`: a plan limit stopped the sync
- `rate_limited`: 429
- `encryption_key`: the account key could not be settled and nothing more specific is known. From 4.4.3 a phone that was offline, or a refused session, while fetching the key reports `offline` / `timeout` / `unauthorized` instead (4.4.1–4.4.2 counted those as `encryption_key`)
- `rejected`: any other 4xx
- `server_error`: a 5xx from the API, or from Cloudflare in front of it (52x)
- `unknown`: anything else, such as a local database or decryption error

**Changed 26 Nov 2026 (after 4.4.0):** the reason used to be read from the error text, and
ApiService's no-network message "Unable to connect to server." contained "server". Up to and
including 4.4.0, `server_error` therefore means mostly *offline* (or a slow answer), and real 500s
were reported as `unknown`; `timeout`, `rate_limited` and `rejected` did not exist. Production
logs for 28 Oct to 26 Nov showed no 5xx on any sync endpoint.

## GA4 custom dimensions

Registered on 24 Nov 2026 in GA4 property `p512318286` (Admin → Custom definitions), so these
parameters can be used in reports and explorations. Data exists only from that date on.

| Dimension | Scope | Parameter / property |
| --- | --- | --- |
| Onboarding choice | Event | `choice` |
| Source | Event | `source` |
| Sign in method | Event | `method` |
| Auth entry | Event | `entry` |
| Prompt attempt | Event | `attempt` |
| Prompt trigger | Event | `trigger` |
| Prompt outcome | Event | `outcome` |
| Permission granted | Event | `granted` |
| Notes bucket | Event | `notes_bucket` |
| Reason | Event | `reason` |
| Note type | Event | `note_type` |
| First run flow | User | `first_run_flow` |

A new parameter needs its own dimension here before it shows up in reports.

**Not registered yet (Dec 2026, early retention):** `widget_offer_result` reuses `outcome`
(already registered as *Prompt outcome*), but these two need new event-scoped dimensions:

| Dimension | Scope | Parameter / property |
| --- | --- | --- |
| Hours since first note | Event | `hours_since_first_bucket` |
| Return day bucket | Event | `day_bucket` |
