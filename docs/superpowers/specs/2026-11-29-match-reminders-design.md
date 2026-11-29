# Match reminders — design

A **match reminder** (see [CONTEXT.md](../../../CONTEXT.md)) is a web push sent at
11:00 Europe/Paris the day before a match, to every device holding a **reminder
subscription** that covers the match's championship.

## Decisions

1. **Audience.** Home club only. A subscription covers either specific championships
   (competition keys, e.g. `2MB`) or the whole home club. One reminder per subscribed
   match; two matches of one championship on the same day give two reminders.
2. **Content (French).**
   - Title: `Demain 16:00 · <competition label>`; no time → `Demain · <competition label>`.
   - Body: `🏠 contre <opponent> · <venue>, <address>` at home, `🚆 chez <opponent> · <venue>, <address>`
     away. Missing address drops `, <address>`; missing venue drops ` · <venue>…`.
   - Tap opens `/?equipe=<competition key>`.
   - No referees, absences or standings. Byes and already-played matches get no reminder.
3. **Timing.** Due from 11:00 Paris time the day before, DST-aware. Before the first send of
   the day the calendar is re-fetched from FFVB; if FFVB fails, the last good copy is used.
   Missed sends (restart, deploy, transient push failure) are retried until 20:00 that day.
   Exactly one reminder per (match, date, device). No correction after a match moves.
4. **Sending.** Native: RFC 8291 aes128gcm encryption and RFC 8292 VAPID (ES256 JWT) in
   `volley_ffi.erl` on OTP `crypto`, pinned by the RFC 8291 §5 test vector. VAPID key pair
   from env vars `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` (base64url, uncompressed point /
   32-byte scalar). VAPID `sub` = `https://volley.apoena.dev`. Push service `404`/`410`
   deletes the subscription; any other failure is retried.
5. **Storage.** SQLite via `sqlight` at `/data/volley.sqlite` on the existing `incidents`
   volume (not renamed). Table `subscriptions` keyed by endpoint; table `sent_reminders`
   with primary key `(match_code, date, endpoint)`, pruned after 7 days.
6. **Subscribing UI.** Bell button next to "Ajouter à mon agenda", home club only. Permission
   asked on tap only. Subscribes to the picked championships; nothing picked = whole club.
   Backend is the source of truth for what a device follows. Filled bell opens a menu listing
   followed championships with a remove button each, plus "Ajouter les championnats affichés"
   when the pick differs. Removing the last one unsubscribes. iOS outside the home screen
   shows an install hint; denied permission shows a blocked state. A web app manifest
   (`display: standalone`) makes the site installable.
7. **Verification.** A confirmation push on every subscribe. No admin send endpoint. Minimal
   service worker: `push` and `notificationclick` only, no caching. Each run logs a summary;
   push failures go to the `/data` incident log.
8. **Input checks.** Endpoint must be `https` on `fcm.googleapis.com`,
   `updates.push.services.mozilla.com`, `*.push.apple.com` or `*.notify.windows.com`.
   `p256dh` must decode to 65 bytes starting `0x04`, `auth` to 16 bytes. Championships must
   exist in the current home-club calendar.
9. **Over time.** Whole-club subscriptions include championships added mid-season. When the
   season changes (`ffvb.season`), championship subscriptions get one last push
   ("Nouvelle saison 2027/2028 : réactivez vos rappels sur volley.apoena.dev.") and are
   deleted; whole-club ones carry on.
10. **Rate limiting.** nginx `limit_req` on `/api/push/`: 10 requests/min per client IP,
    burst 5, `429`, client IP taken from Traefik's `X-Forwarded-For` (private ranges trusted).
    Backend caps subscriptions at 2,000: a new endpoint past the cap gets `503` plus an
    incident line; existing endpoints may still re-subscribe.
