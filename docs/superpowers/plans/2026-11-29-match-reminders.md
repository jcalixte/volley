# Match Reminders Implementation Plan

> **Superseded in part (2026-12-20):** the Web Push encryption and VAPID signing this plan writes in `volley_ffi.erl` and `volley/webpush.gleam` now come from the [`apoena_webpush`](https://hex.pm/packages/apoena_webpush) package. `volley/webpush.gleam` is a thin adapter over it, and the FFI keeps only `pdf_text`, `getenv` and `rescue`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Send a web push at 11:00 Paris time the day before each home-club match to every device subscribed to that match's championship.

**Architecture:** The Gleam backend gains a SQLite store (subscriptions + sent log), a native web-push sender (Erlang `crypto` FFI), a 5-minute ticking job that sends due reminders between 11:00 and 20:00 Paris time, and `/api/push/*` routes. nginx rate-limits those routes. The Vue SPA gains a manifest, a minimal service worker and a bell menu next to the agenda menu.

**Tech Stack:** Gleam (wisp, mist, gleam_httpc, sqlight 1.2), Erlang/OTP `crypto`, nginx, Vue 3 + DaisyUI, vitest.

**Spec:** [`docs/superpowers/specs/2026-11-29-match-reminders-design.md`](../specs/2026-11-29-match-reminders-design.md)

## Global Constraints

- Home club only (`ffvb.club_code` = `0941410`); `?club=` pages show no bell and the API ignores other clubs.
- All user-facing copy in French, exactly as the spec words it.
- Paris local time with EU DST rules (last Sunday of March 01:00 UTC → last Sunday of October 01:00 UTC is UTC+2, otherwise UTC+1). No fixed offset.
- Send window: 11:00 ≤ Paris local time < 20:00, on the day before the match.
- Subscription cap: 2,000. nginx: `rate=10r/m`, `burst=5 nodelay`, `limit_req_status 429`.
- Endpoint allowlist: `https` and host `fcm.googleapis.com`, `updates.push.services.mozilla.com`, or ending in `.push.apple.com` / `.notify.windows.com`.
- VAPID `sub` = `https://volley.apoena.dev`; env vars `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` (base64url, no padding). Database path env `VOLLEY_DB`, default `/data/volley.sqlite`.
- Push request headers: `Content-Encoding: aes128gcm`, `TTL: 86400`, `Urgency: normal`, `Authorization: vapid t=<jwt>, k=<public key>`. JWT `exp` = now + 12 h.
- Node: pnpm. Commits: Conventional Commits, no co-author trailer.
- Backend checks: `cd backend && gleam format --check src test && gleam test`. Frontend checks: `pnpm test && pnpm build && pnpm lint && pnpm fmt:check`.

## Review Focus

1. **Transient push failure** (push service answers `429`, `500`, timeout): the reminder must be retried on the next tick, not recorded as sent and not deleting the subscription. Pinned in Task 6 (`job_retries_after_transient_failure_test`).
2. **Match with no time yet** (FFVB leaves `time` empty): title must read `Demain · <label>`, not `Demain  · `. Pinned in Task 4.
3. **Bye or already-played match tomorrow** (empty opponent, or `sets` filled for a forfeit): no reminder. Pinned in Task 4 (`due_skips_byes_and_played_test`).
4. **DST change weekend**: a reminder for Monday 2027-03-29 sent on Sunday 2027-03-28 still goes out at 11:00 local (09:00 UTC), not 10:00 or 12:00. Pinned in Task 1.
5. **Same browser re-subscribing after clearing site data** (same endpoint, new keys): keys are replaced, the cap is not consumed twice, and there is no duplicate row. Pinned in Task 3 (`upsert_replaces_keys_test`).

---

### Task 1: Paris local time

**Files:**

- Create: `backend/src/volley/paris.gleam`
- Test: `backend/test/paris_test.gleam`

**Interfaces:**

- Produces:
  - `pub fn offset_seconds(at: Timestamp) -> Int` (3600 or 7200)
  - `pub fn local(at: Timestamp) -> #(String, Int)`: Paris date `YYYY-MM-DD` and minutes since local midnight
  - `pub fn add_days(date: String, days: Int) -> String`
  - `pub fn weekday(date: String) -> String`: French lowercase weekday (`"lundi"` … `"dimanche"`)

- [ ] **Step 1: Write the failing tests**

```gleam
import gleam/time/timestamp
import volley/paris

pub fn winter_offset_test() {
  // 2026-12-05T10:00:00Z
  let assert #("2026-12-05", 660) = paris.local(timestamp.from_unix_seconds(1_796_464_800))
}

pub fn dst_starts_on_last_sunday_of_march_test() {
  // 2027-03-28T00:59:59Z is still winter, 01:00:00Z is summer
  let assert 3600 = paris.offset_seconds(timestamp.from_unix_seconds(1_806_195_599))
  let assert 7200 = paris.offset_seconds(timestamp.from_unix_seconds(1_806_195_600))
  // 09:00Z on that Sunday is 11:00 in Paris
  let assert #("2027-03-28", 660) = paris.local(timestamp.from_unix_seconds(1_806_224_400))
}

pub fn dst_ends_on_last_sunday_of_october_test() {
  // 2026-10-25T00:59:59Z summer, 01:00:00Z winter
  let assert 7200 = paris.offset_seconds(timestamp.from_unix_seconds(1_792_889_999))
  let assert 3600 = paris.offset_seconds(timestamp.from_unix_seconds(1_792_890_000))
}

pub fn add_days_crosses_month_and_year_test() {
  let assert "2027-01-01" = paris.add_days("2026-12-31", 1)
  let assert "2027-03-01" = paris.add_days("2027-02-28", 1)
}

pub fn weekday_test() {
  let assert "samedi" = paris.weekday("2026-11-28")
  let assert "vendredi" = paris.weekday("2027-01-01")
}
```

- [ ] **Step 2: Run `cd backend && gleam test`.** Expected: FAIL, module `volley/paris` not found.

- [ ] **Step 3: Implement `volley/paris.gleam`.** Build on `gleam/time/calendar` and `timestamp.to_calendar(at, duration.seconds(offset))`. For "last Sunday of month", compute weekday from days since epoch (1970-01-01 was a Thursday). `add_days` parses the date, converts to a UTC timestamp at noon, adds `days * 86_400` and formats it back.

- [ ] **Step 4: Run `gleam test`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(paris): add DST-aware Paris local time`

---

### Task 2: Web push crypto and sender

**Files:**

- Modify: `backend/src/volley_ffi.erl` (add exports)
- Create: `backend/src/volley/webpush.gleam`
- Test: `backend/test/webpush_test.gleam`
- Modify: `README.md` (VAPID keygen one-liner, in Task 9)

**Interfaces:**

- Produces:
  - `pub type Vapid { Vapid(public_key: BitArray, private_key: BitArray) }` (65-byte point, 32-byte scalar)
  - `pub type Target { Target(endpoint: String, p256dh: BitArray, auth: BitArray) }`
  - `pub type Outcome { Delivered  Gone  Failed(reason: String) }`. `Gone` = HTTP 404/410; every other non-2xx or transport error = `Failed`.
  - `pub fn vapid_from_env() -> Result(Vapid, Nil)` reads `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY`
  - `pub fn encrypt(plaintext: BitArray, target: Target, salt: BitArray, server_private: BitArray, server_public: BitArray) -> BitArray`: deterministic, returns the full aes128gcm body (header + single record)
  - `pub fn jwt(audience: String, subject: String, expires: Int, vapid: Vapid) -> String`
  - `pub fn send(target: Target, payload: String, vapid: Vapid) -> Outcome`: random salt and ephemeral key, audience = scheme + host of the endpoint
- FFI (Erlang): `ecdh(PeerPublic, OwnPrivate) -> Secret`, `generate_p256() -> {Public, Private}`, `aes128gcm(Key, Nonce, Plain) -> CipherWithTag`, `hmac_sha256(Key, Data)`, `es256_sign(Data, Private) -> RawRS64`, `es256_verify(Data, RawRS64, Public) -> boolean()`, `getenv(Name) -> {ok, Bin} | {error, nil}`

- [ ] **Step 1: Write the failing tests**

  - `encrypt_matches_rfc8291_example_test`: take every input (plaintext "When I grow up, I want to be a watermelon", `ua_public`, `auth_secret`, `as_private`, `as_public`, `salt`) and the expected body **verbatim from RFC 8291 §5** (https://www.rfc-editor.org/rfc/rfc8291#section-5), decode with `bit_array.base64_url_decode`, and assert `webpush.encrypt(...) == expected`. The RFC uses record size 4096 and pads the single record with `0x02` and no extra padding; match that.
  - `jwt_verifies_with_public_key_test`: generate a key pair via the FFI, call `jwt("https://fcm.googleapis.com", "https://volley.apoena.dev", 1_800_000_000, vapid)`, split on `.`, assert the header decodes to `{"typ":"JWT","alg":"ES256"}`, the claims contain `"aud":"https://fcm.googleapis.com"`, `"exp":1800000000`, `"sub":"https://volley.apoena.dev"`, and `es256_verify(header <> "." <> claims, signature, public)` is `True`.
  - `audience_test`: `webpush.audience("https://fcm.googleapis.com/fcm/send/abc") == "https://fcm.googleapis.com"` (expose `pub fn audience(endpoint: String) -> String`).

- [ ] **Step 2: Run `gleam test`.** Expected: FAIL, `volley/webpush` not found.

- [ ] **Step 3: Implement the FFI and `webpush.gleam`.** Follow RFC 8291 §3.3–3.4 key derivation (HKDF with `"WebPush: info\0" ‖ ua_public ‖ as_public`, then `"Content-Encoding: aes128gcm\0"` and `"Content-Encoding: nonce\0"`). The header is `salt(16) ‖ rs=4096 (u32 BE) ‖ idlen=65 ‖ as_public`. In `es256_sign`, `crypto:sign(ecdsa, sha256, Data, [Priv, prime256v1])` returns DER: decode with `public_key:der_decode('ECDSA-Sig-Value', Der)` and left-pad r and s to 32 bytes each. `send` uses `gleam_httpc` `send_bits` with the global-constraint headers.

- [ ] **Step 4: Run `gleam test`.** Expected: PASS, including the byte-exact RFC vector.

- [ ] **Step 5: Commit** `feat(webpush): encrypt and sign web push natively`

---

### Task 3: SQLite store

**Files:**

- Modify: `backend/gleam.toml` (`sqlight = ">= 1.2.0 and < 2.0.0"`), `backend/manifest.toml` (via `gleam add sqlight`)
- Modify: `backend/Dockerfile`: `RUN apk add --no-cache build-base` in the build stage, before `gleam export`
- Modify: `docker-compose.yml`: the volume comment now says it holds the failure log and `volley.sqlite`
- Create: `backend/src/volley/store.gleam`
- Test: `backend/test/store_test.gleam`

**Interfaces:**

- Consumes: `webpush.Target`
- Produces:
  - `pub type Scope { WholeClub  Championships(keys: List(String)) }`
  - `pub type Subscription { Subscription(target: Target, scope: Scope, season: String) }`
  - `pub type StoreError { Full  Database(String) }`
  - `pub const capacity = 2000`
  - `pub fn open(path: String) -> Result(sqlight.Connection, String)`: creates both tables if absent
  - `pub fn upsert(db, subscription: Subscription) -> Result(Nil, StoreError)`: `Full` only when the endpoint is new and the count is ≥ `capacity`
  - `pub fn find(db, endpoint: String) -> Option(Subscription)`
  - `pub fn delete(db, endpoint: String) -> Nil`
  - `pub fn covering(db, competition_key: String) -> List(Subscription)`: whole-club rows plus rows listing the key
  - `pub fn all(db) -> List(Subscription)`
  - `pub fn was_sent(db, match_code: String, date: String, endpoint: String) -> Bool`
  - `pub fn mark_sent(db, match_code: String, date: String, endpoint: String) -> Nil` (`INSERT OR IGNORE`)
  - `pub fn prune_sent(db, before: String) -> Nil` deletes rows with `date < before`

Schema: `subscriptions(endpoint TEXT PRIMARY KEY, p256dh BLOB NOT NULL, auth BLOB NOT NULL, scope TEXT NOT NULL, season TEXT NOT NULL)`, where `scope` is `*` for the whole club and comma-joined keys otherwise; `sent_reminders(match_code TEXT, date TEXT, endpoint TEXT, PRIMARY KEY (match_code, date, endpoint))`.

- [ ] **Step 1: Write the failing tests** against `store.open(":memory:")`:
  - `upsert_then_find_test`: round-trips both `WholeClub` and `Championships(["2MB", "PFA"])`.
  - `upsert_replaces_keys_test`: same endpoint twice with different `p256dh` → `find` returns the second keys and `list.length(store.all(db)) == 1`.
  - `capacity_rejects_new_endpoint_only_test`: insert `capacity` rows (one transaction for speed); a new endpoint → `Error(Full)`; re-upserting an existing endpoint → `Ok(Nil)`.
  - `covering_test`: rows `WholeClub`, `["2MB"]`, `["PFA"]` → `covering(db, "2MB")` returns exactly the first two.
  - `sent_log_test`: `was_sent` False → `mark_sent` → True; `mark_sent` twice doesn't error; `prune_sent(db, "2026-12-01")` removes a `"2026-11-30"` row and keeps `"2026-12-01"`.

- [ ] **Step 2: Run `gleam test`.** Expected: FAIL. If `esqlite` fails to compile locally for lack of a C compiler, stop and report it rather than switching libraries.

- [ ] **Step 3: Implement `store.gleam`** with `sqlight.query`/`sqlight.exec` and parameterised statements only.

- [ ] **Step 4: Run `gleam test`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(store): persist reminder subscriptions in SQLite`

---

### Task 4: Reminder content

**Files:**

- Create: `backend/src/volley/reminder.gleam`
- Test: `backend/test/reminder_test.gleam`

**Interfaces:**

- Consumes: `ffvb.Match`, `ffvb.competition_key`, `ffvb.competition_label`, `store.Scope`, `paris.add_days`, `paris.weekday`
- Produces:
  - `pub type Notification { Notification(title: String, body: String, url: String) }`
  - `pub fn due(matches: List(Match), date: String) -> List(Match)`: unplayed (`sets == ""`), `date` matches, `opponent != ""`
  - `pub fn for_match(match: Match, address: Option(String)) -> Notification`
  - `pub fn confirmation(scope: Scope, label: fn(String) -> String, next: Option(Match)) -> Notification`
  - `pub fn season_over(season: String) -> Notification`
  - `pub fn to_json(notification: Notification) -> String`: `{"title":…,"body":…,"url":…}`

Exact copy:

- `for_match` title: `"Demain " <> time <> " · " <> label`, or `"Demain · " <> label` when `time == ""`. Body: `"🏠 contre "` or `"🚆 chez "` + opponent, then `" · " <> venue` if non-empty, then `", " <> address` if `Some`. URL `"/?equipe=" <> key`.
- `confirmation` title `"Rappels activés"`. Body: scope label (`"Toutes les équipes"` for `WholeClub`, otherwise labels joined by `" + "`) then `" · Prochain rappel : " <> weekday(add_days(next.date, -1)) <> " 11:00 pour " <> next.opponent`, or `" · Aucun match à venir pour l'instant."` when `next` is `None`. URL `"/"`.
- `season_over` title `"Nouvelle saison " <> season`, body `"Réactivez vos rappels sur volley.apoena.dev."`, URL `"/"`.

- [ ] **Step 1: Write the failing tests:**
  - `home_reminder_test`: 2MB match at 16:00, home vs `PARIS VOLLEY CLUB`, venue `BROSSOLETTE`, address `Some("12 avenue X, 94100 Saint-Maur")` → title `"Demain 16:00 · Nationale 2 Masculine · Poule B"`, body `"🏠 contre PARIS VOLLEY CLUB · BROSSOLETTE, 12 avenue X, 94100 Saint-Maur"`, url `"/?equipe=2MB"`.
  - `away_reminder_without_address_test`: body `"🚆 chez PARIS VOLLEY CLUB · PALAIS DES SPORTS"`.
  - `reminder_without_time_test`: `time: ""` → title `"Demain · Nationale 2 Masculine · Poule B"`.
  - `due_skips_byes_and_played_test`: of four matches on `"2026-12-05"` (normal, bye with `opponent: ""`, played with `sets: "3/1"`, other date) only the first is due.
  - `confirmation_test`: `Championships(["2MB"])` with next match on `2026-12-05` (a Saturday) → body `"Nationale 2 Masculine · Poule B · Prochain rappel : vendredi 11:00 pour PARIS VOLLEY CLUB"`; `WholeClub` with `None` → `"Toutes les équipes · Aucun match à venir pour l'instant."`.

- [ ] **Step 2: Run `gleam test`.** Expected: FAIL.
- [ ] **Step 3: Implement `reminder.gleam`.**
- [ ] **Step 4: Run `gleam test`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(reminder): compose match reminder notifications`

---

### Task 5: Push API routes

**Files:**

- Create: `backend/src/volley/push_api.gleam`
- Modify: `backend/src/volley.gleam`: open the store from `VOLLEY_DB` (`/data/volley.sqlite` default) and `vapid_from_env()` in `main`, add both to a context passed to `handle_request`, route `["api", "push", ..]`
- Test: `backend/test/push_api_test.gleam`

**Interfaces:**

- Consumes: `store.*`, `webpush.Vapid`, `webpush.send`, `reminder.confirmation`, `reminder.to_json`
- Produces:
  - `pub fn allowed_endpoint(endpoint: String) -> Bool`
  - `pub fn decode_request(body: String, known: List(String), season: String) -> Result(store.Subscription, String)`. Body shape: `{"endpoint": str, "keys": {"p256dh": b64url, "auth": b64url}, "championships": [str]}`; `[]` means `WholeClub`.
  - `pub fn handle(req: wisp.Request, db: sqlight.Connection, vapid: Option(Vapid), matches: fn() -> List(Match)) -> wisp.Response`

Routes (all `503` when `vapid` is `None`):

- `GET /api/push/key` → `200 {"key": "<VAPID public key b64url>"}`
- `GET /api/push/subscription?endpoint=<url>` → `200 {"championships": [...]}` (`[]` for whole club) or `404`
- `POST /api/push/subscription` → `400` invalid, `503` on `Full` (plus `incidents.record(document: "push subscription", served: "refused", reason: "capacity reached")`), else `204` and spawn an unlinked process sending the confirmation (next due match for that scope, from today on)
- `DELETE /api/push/subscription?endpoint=<url>` → `204`

- [ ] **Step 1: Write the failing tests:**
  - `allowed_endpoint_test`: True for `https://fcm.googleapis.com/fcm/send/x`, `https://updates.push.services.mozilla.com/wpush/v2/x`, `https://web.push.apple.com/x`, `https://wns2-db5p.notify.windows.com/w/?token=x`. False for `http://fcm.googleapis.com/x`, `https://fcm.googleapis.com.evil.com/x`, `https://evilpush.apple.com/x`, `https://10.0.0.1/x`, `https://api:8000/x`, `not a url`.
  - `decode_request_test`: valid body → `Ok` with `Championships(["2MB"])` and the given season; `"championships": []` → `WholeClub`; `p256dh` of 64 bytes → `Error`; `auth` of 15 bytes → `Error`; championship `"ZZZ"` not in `known` → `Error`; disallowed endpoint → `Error`.
  - `handle_roundtrip_test`: using `wisp/simulate` with an in-memory store and a test `Vapid`, POST then GET returns `{"championships":["2MB"]}`, DELETE then GET returns `404`. Point the endpoint at `https://fcm.googleapis.com/test` and expect the confirmation send to fail harmlessly in the background.

- [ ] **Step 2: Run `gleam test`.** Expected: FAIL.
- [ ] **Step 3: Implement `push_api.gleam` and wire it into `volley.gleam`.** If `VAPID_*` is unset, log one warning at startup and keep serving the calendar. A store that fails to open is fatal (`let assert`), the same way the caches are.
- [ ] **Step 4: Run `gleam test`, then `cd backend && VOLLEY_DB=/tmp/volley.sqlite gleam run` and `curl -i localhost:8000/api/push/key`.** Expected: `503` without env vars; `200` with a generated pair.
- [ ] **Step 5: Commit** `feat(push): add reminder subscription API`

---

### Task 6: Reminder job

**Files:**

- Create: `backend/src/volley/reminder_job.gleam`
- Modify: `backend/src/volley.gleam`: spawn the job loop in `main`
- Test: `backend/test/reminder_job_test.gleam`

**Interfaces:**

- Consumes: `paris.local`, `paris.add_days`, `reminder.*`, `store.*`, `webpush.Outcome`
- Produces:
  - `pub fn in_window(minutes: Int) -> Bool` (660 ≤ m < 1200)
  - `pub type Deps { Deps(db: sqlight.Connection, matches: fn(Bool) -> List(Match), address: fn(Match) -> Option(String), send: fn(webpush.Target, String) -> webpush.Outcome) }`. `matches(True)` forces an FFVB refresh, `matches(False)` reads the cache.
  - `pub type Summary { Summary(due: Int, sent: Int, gone: Int, failed: Int) }`
  - `pub fn tick(deps: Deps, now: Timestamp) -> Summary`
  - `pub fn roll_season(deps: Deps, season: String) -> Nil`

`tick` algorithm: if not `in_window`, return zeros. `tomorrow = add_days(today, 1)`. Using `matches(False)`, if no `(match, subscriber)` pair is unsent, return. Otherwise re-read with `matches(True)` (the closure falls back to the last good copy on failure), then for each due match and each `covering` subscriber not `was_sent`: `send`; `Delivered` → `mark_sent`; `Gone` → `store.delete`; `Failed(r)` → `incidents.record(document: "push " <> match.code, served: "retry next tick", reason: r)` and no mark. Finally `prune_sent(add_days(today, -7))`. `volley.gleam` loops `tick` every 300_000 ms and logs `"reminders <date>: <due> due, <sent> sent, <gone> expired, <failed> failed"` when `due > 0`.

`roll_season`: for each subscription whose `season != season`: `Championships` → send `season_over(season)` then delete; `WholeClub` → upsert with the new season. Called once at startup.

- [ ] **Step 1: Write the failing tests** with an in-memory store, a fake `send` that records calls into a process `Subject`, and fixed timestamps (Paris 2026-12-04, a Friday):
  - `in_window_test`: 659 False, 660 True, 1199 True, 1200 False.
  - `job_sends_once_test`: at 11:00 a 2MB match on `2026-12-05` with one `WholeClub` and one `["PFA"]` subscriber → one send, to the whole-club endpoint; a second `tick` at 11:05 → no send.
  - `job_waits_until_eleven_test`: at 10:55 → no send.
  - `job_forces_refresh_only_when_something_is_due_test`: `matches(True)` is called once in the first tick and not at all in the second.
  - `job_retries_after_transient_failure_test`: `send` returns `Failed("500")` → not marked and the subscription is kept; the next tick with `send` returning `Delivered` sends it.
  - `job_deletes_gone_subscription_test`: `Gone` → `store.find` returns `None`.
  - `roll_season_test`: season `"2026/2027"` rows, one `Championships` and one `WholeClub`, rolled to `"2027/2028"` → one `season_over` send, the championship row deleted, the whole-club row now has season `"2027/2028"`.
- [ ] **Step 2: Run `gleam test`.** Expected: FAIL.
- [ ] **Step 3: Implement `reminder_job.gleam` and spawn it from `main`** (only when `vapid` is `Some`). Build `matches` from the existing `current`/`refresh` helpers, `True` meaning refresh regardless of TTL, and `address` from `known_address`.
- [ ] **Step 4: Run `gleam test`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(reminder): send match reminders at 11:00 the day before`

---

### Task 7: nginx rate limiting

**Files:**

- Modify: `nginx.conf`

- [ ] **Step 1: Edit `nginx.conf`.** Add `limit_req_zone $binary_remote_addr zone=push:1m rate=10r/m;` above the `server` block (conf.d files are included in the `http` context). Inside `server`, add `set_real_ip_from` for `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`, plus `real_ip_header X-Forwarded-For;` and `real_ip_recursive on;`. Add `location /api/push/` with `limit_req zone=push burst=5 nodelay; limit_req_status 429;` and the same `proxy_pass` and headers as `/api/`. Add a comment explaining why the real-IP lines exist (Traefik sits in front of nginx).
- [ ] **Step 2: Verify.** If `nginx` is on PATH, run `nginx -t -c` on a wrapper `http { include …; }` config. Otherwise, re-read the diff against the nginx docs for `limit_req` and `ngx_http_realip_module` (included in `nginx:alpine`) and say in the commit body that it was not syntax-checked locally.
- [ ] **Step 3: Commit** `feat(nginx): rate-limit the push API per client IP`

---

### Task 8: Installable app and service worker

**Files:**

- Create: `public/manifest.webmanifest`, `public/sw.js`, `public/icon-192.png`, `public/icon-512.png`, `public/apple-touch-icon.png`
- Modify: `index.html` (`<link rel="manifest">`, `<link rel="apple-touch-icon">`, `<meta name="theme-color">`)
- Modify: `src/main.ts` (register `/sw.js` when `"serviceWorker" in navigator`)

- [ ] **Step 1: Generate icons** with `rsvg-convert -w 192 -h 192 public/favicon.svg -o public/icon-192.png` (also 512 and 180 for the apple icon). Check with `file public/*.png`.
- [ ] **Step 2: Write the manifest:** `name` "Volley · VGA Saint-Maur", `short_name` "Volley", `start_url` "/", `display` "standalone", theme/background colours from `src/style.css`'s primary/base, and both icons.
- [ ] **Step 3: Write `sw.js`:**

```js
self.addEventListener("push", (event) => {
  const { title, body, url } = event.data.json()
  event.waitUntil(
    self.registration.showNotification(title, { body, icon: "/icon-192.png", data: { url } }),
  )
})

self.addEventListener("notificationclick", (event) => {
  event.notification.close()
  const url = new URL(event.notification.data.url, self.location.origin).href
  event.waitUntil(
    clients.matchAll({ type: "window", includeUncontrolled: true }).then((windows) => {
      const open = windows.find((w) => new URL(w.url).origin === self.location.origin)
      return open ? open.navigate(url).then((w) => w.focus()) : clients.openWindow(url)
    }),
  )
})
```

No `fetch` handler, no caching.

- [ ] **Step 4: Run `pnpm build`.** Then check `dist/` contains `sw.js`, `manifest.webmanifest` and the icons, and that `dist/index.html` links the manifest.
- [ ] **Step 5: Commit** `feat(pwa): add manifest and push service worker`

---

### Task 9: Bell menu

**Files:**

- Create: `src/lib/push.ts`, `src/lib/push.test.ts`
- Create: `src/components/ReminderMenu.vue`, `src/components/ReminderMenu.test.ts`
- Modify: `src/App.vue`: render `<ReminderMenu v-if="homeClub" :competitions="activeCompetitions" :labels="…key→label map…" />` next to `AgendaMenu`
- Modify: `README.md`: a "Match reminders" section (what, when, VAPID env vars and the keygen one-liner below, `VOLLEY_DB` for local dev), reword "no scheduled job and no database" to say the calendar itself needs neither while reminders keep a small SQLite file

Keygen one-liner for the README:
`erl -noshell -eval '{Pub, Priv} = crypto:generate_key(ecdh, prime256v1), io:format("VAPID_PUBLIC_KEY=~s~nVAPID_PRIVATE_KEY=~s~n", [base64:encode(Pub, #{mode => urlsafe, padding => false}), base64:encode(Priv, #{mode => urlsafe, padding => false})]), halt().'`

**Interfaces:**

- Produces (`src/lib/push.ts`):
  - `type PushSupport = "supported" | "ios-install" | "unsupported"`
  - `function pushSupport(nav = navigator, win = window): PushSupport`: `"ios-install"` when the user agent is iOS, `PushManager` is missing and the page is not `display-mode: standalone`
  - `function followed(): Promise<string[] | "club" | null>`: `null` when there is no browser subscription or the backend answers `404`
  - `function follow(championships: string[]): Promise<void>`: requests permission, `pushManager.subscribe({ userVisibleOnly: true, applicationServerKey })` with the key from `/api/push/key`, then POSTs
  - `function unfollow(): Promise<void>`: DELETE, then `subscription.unsubscribe()`
  - `function base64UrlToBytes(value: string): Uint8Array`

Menu states and copy:

- Not followed: button `🔔 Rappels de match`. The menu says "La veille de chaque match à 11:00." with action `Activer pour <agendaLabel>`.
- Followed: button `🔔 Rappels activés` (filled bell icon). The menu lists each followed championship label, or "Toutes les équipes", with a remove button each; it adds `Ajouter les championnats affichés` when `activeCompetitions` differs from the followed set (sends the union; with whole club nothing is added). Removing the last one calls `unfollow`.
- `ios-install`: menu text "Sur iPhone, ajoutez d'abord le site à l'écran d'accueil (Partager → Sur l'écran d'accueil)."
- `Notification.permission === "denied"`: muted button. The menu says "Les notifications sont bloquées pour ce site dans les réglages du navigateur."
- `unsupported`: the component renders nothing.

- [ ] **Step 1: Write the failing tests:**
  - `push.test.ts`: `base64UrlToBytes("AQID") ` equals `[1,2,3]`. `pushSupport` returns `"ios-install"` for an iPhone UA without `PushManager` and not standalone, `"supported"` with `PushManager`, and `"unsupported"` for a desktop UA without it. `follow(["2MB"])` (with mocked `fetch`, `Notification.requestPermission` → `"granted"` and `navigator.serviceWorker.ready`) POSTs `{"endpoint", "keys": {"p256dh", "auth"}, "championships": ["2MB"]}` to `/api/push/subscription`.
  - `ReminderMenu.test.ts`: not followed shows "Activer pour"; followed `["2MB"]` with active `["2MB","PFA"]` shows "Ajouter les championnats affichés"; `ios-install` shows the iPhone hint; `unsupported` renders nothing.
- [ ] **Step 2: Run `pnpm test`.** Expected: FAIL.
- [ ] **Step 3: Implement `push.ts`, `ReminderMenu.vue` (DaisyUI dropdown like `AgendaMenu`, Tabler bell icons `bell` / `bell-ringing-filled`), the App wiring and the README changes.**
- [ ] **Step 4: Run `pnpm test && pnpm build && pnpm lint && pnpm fmt:check` and `cd backend && gleam format --check src test && gleam test`.** Expected: all pass.
- [ ] **Step 5: Commit** `feat(reminders): add the reminder bell menu`

---

### Deploy checklist (after merge, by hand)

- Generate the VAPID pair with the README one-liner and set `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` on the Coolify `api` service.
- After deploy: `curl -s https://volley.apoena.dev/api/push/key` returns a key. Subscribe from a phone; the confirmation push arrives within seconds. Firing 20 rapid `curl` requests at `/api/push/key` gets some `429`s.
