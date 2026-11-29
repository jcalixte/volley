# volley

Every match of **Vie au Grand Air de Saint-Maur** — all teams, all competitions — on one page.

Deployed at https://volley.apoena.dev

## Where the data comes from

FFVB publishes results through a frameset that shows one _poule_ at a time, so a club
with five championships is spread over five pages. Behind that frameset sits an export
endpoint that returns the club's entire season in a single request:

```
POST https://www.ffvbbeach.org/ffvbapp/resu/vbspo_calendrier_export_club.php
cnclub=0941410&cal_saison=2026/2027&typ_edition=E&type=RES
```

It answers with a `;`-separated, windows-1252 file — 98 rows for 2026/2027 — carrying
fixtures and results in the same shape: the `Set` and `Score` columns are empty until a
match is played, then filled in. Re-fetching that one file is the whole update mechanism.
There is no scraper, and the calendar itself needs no scheduled job and no database; only
the match reminders below keep a small SQLite file.

The backend fetches it at most every 15 minutes on weekends, when nearly every match is
played, and every 6 hours on weekdays. It keeps the last good response indefinitely so that
an FFVB outage degrades to a slightly old calendar rather than an error page.

## Layout

```
src/            Vue 3 SPA — the page
backend/        Gleam (wisp + mist) — GET /api/matches, /api/standings, /api/push/*
nginx.conf      serves the SPA and proxies /api to the backend
```

`GET /api/matches` returns:

```json
{
  "club": "VIE AU GRAND AIR DE ST MAUR",
  "season": "2026/2027",
  "fetchedAt": 1788507000,
  "stale": false,
  "matches": [
    {
      "code": "2MB004",
      "poule": "2MB",
      "entity": "ABCCS",
      "round": "01",
      "date": "2026-09-27",
      "time": "16:00",
      "team": "VIE AU GRAND AIR DE ST MAUR",
      "opponent": "PARIS VOLLEY CLUB",
      "opponentCode": "0758425",
      "atHome": true,
      "venue": "BROSSOLETTE",
      "sets": "",
      "score": "",
      "referees": ["GARRAUT LORENZO"]
    }
  ]
}
```

`stale: true` means FFVB could not be reached and this is the last good copy.

Both endpoints take `?club=<7-digit FFVB code>` to show another club instead, e.g.
`/api/matches?club=0885362` for Épinal Golbey. The page does the same with
`/?club=0885362`: every opponent and every ranking line links there. Other clubs
get no agenda feed and no player absences, which are ours. The backend keeps the
last 100 clubs asked for and evicts the one fetched longest ago.

`GET /api/standings` returns the standing of every poule the club plays in, from a
second whole-club page FFVB publishes — `planning_club_class.php?cnclub=0941410`. One
request again, so the ranking costs no per-poule scraping:

```json
{
  "season": "2026/2027",
  "fetchedAt": 1788507000,
  "stale": false,
  "tables": [
    {
      "key": "2MB",
      "title": "NATIONALE 2 MASCULINE - POULE B",
      "level": "NAT",
      "entity": "ABCCS",
      "ffvbUrl": "https://www.ffvbbeach.org/ffvbapp/resu/vbspo_calendrier.php?saison=2026%2F2027&codent=ABCCS&poule=2MB",
      "rows": [
        {
          "rank": 5,
          "team": "VIE AU GRAND AIR DE ST MAUR",
          "clubCode": "0941410",
          "ours": true,
          "points": 4,
          "played": 3,
          "won": 2,
          "lost": 1,
          "forfeits": 0,
          "setsWon": 7,
          "setsLost": 7,
          "setRatio": "1.000",
          "pointsWon": 311,
          "pointsLost": 306,
          "pointRatio": "1.016"
        }
      ]
    }
  ]
}
```

That page is hand-built PHP HTML, so it is read positionally rather than with a DOM:
a `<tr>` carrying `titrepoule` opens a table, a `<tr>` carrying the magnifier icon is
one team's line, and the nineteen first `<td>`s of that line are the columns FFVB
prints. An empty cell is how FFVB writes a zero, and `MAX` is how it writes a set ratio
with no set conceded — which is why the two ratios stay strings.

`key` is the poule code, the same key the matches carry, so a championship and its table
line up without a lookup table. Our own lines are found by the club code FFVB stamps on
each row rather than by name: the departmental poule calls us "VGA ST MAUR 3" where the
national one spells the club out.

`GET /api/calendar.ics` returns the same fixtures as an iCalendar feed, narrowed to one
championship with `?equipe=<competitionKey>`. It is meant to be **subscribed** to, not
downloaded: FFVB moves fixtures during the season, and a subscription picks that up where
an imported file stays wrong. Events carry `TZID=Europe/Paris` with the DST rules (a fixed
offset would be an hour out for half the season), a stable `UID` per match code so a moved
fixture updates in place rather than duplicating, and `DURATION:PT2H` instead of a `DTEND`.

The page offers three ways in, because no single one reaches every phone: `webcal://` for
Apple Calendar and Outlook, `calendar.google.com/calendar/r?cid=<https feed>` for Google
Calendar, and the raw https address to paste by hand. Android registers no `webcal://`
handler, so on Firefox for Android that link loads nothing at all.

### Reading a poule code

The backend derives the competition key, label and FFVB link and ships them in the JSON,
so the page renders what it is given rather than re-deriving the same rules in TypeScript.

Codes are positional. `2MB` is level 2, **M**asculine, poule **B** — which is exactly how
FFVB titles it, "NATIONALE 2 MASCULINE - POULE B". Regional codes carry a fourth letter
for the phase: `1MAA` is the _aller_, `1MAR` the _retour_ of the same championship, so the
page folds them into one filter. FFVB does not publish names for its regional poules, so
those keep their code rather than an invented label.

The page opens on whichever championship you last picked, and puts it in the URL as
`?equipe=2MB`, so a link to one team's fixtures can be shared. A remembered code that no
longer exists — poules are renumbered between seasons — falls back to showing every team.

Each venue links to a Google Maps search. FFVB publishes the hall's street address only
inside the per-match PDF, so the page searches for the hall name plus its town instead —
the name alone is ambiguous ("PALAIS DES SPORTS", "GYMNASE MUNICIPAL"), but the host club
names the town, and home games are always in Saint-Maur.

The **Classement** tab shows the standing of the picked championship, or of every one of
them when no team is picked, with the club's own lines highlighted. It is fetched only
once that tab is opened — the standings page is a far bigger document than the calendar
export, and most visits never ask for it. FFVB publishes no table for the youth poules,
which the tab says rather than showing an empty page.

Fixtures played while a regular is away carry a flag: the setter is in Japan from
17 November 2026 to 15 February 2027, so every match in that window shows 🇯🇵. The window
lives in `src/lib/absences.ts` as two `YYYY-MM-DD` strings compared against the FFVB date
string, which keeps the boundary days unambiguous — no timezone is involved.

Team names are not a usable grouping key: two different squads both appear as
"VIE AU GRAND AIR DE ST MAUR", and "… 2" plays both a men's and a women's championship.
The poule is the identity.

## Match reminders

The bell next to "Ajouter à mon agenda" turns on a web push the day before each match, from
11:00 Paris time, for the picked championships or, with none picked, the whole club. It
shows on our club's page only. Permission is asked on tap; on iPhone the site must first
be added to the home screen. A device can later add the championships on screen or remove
them one by one; removing the last one unsubscribes it.

The backend checks every 5 minutes for matches due tomorrow and sends each reminder once
per device, retrying missed sends until 20:00. Subscriptions and sent reminders live in a
SQLite file at `VOLLEY_DB`, `/data/volley.sqlite` by default, on the same volume as the
incident log. When that file cannot be opened, the API logs why and runs with reminders
off. For local development, point it somewhere writable, from `backend/`:

```bash
cd backend
VOLLEY_DB=/tmp/volley.sqlite gleam run
```

Pushes are signed with a VAPID key pair from `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY`
(base64url, no padding). Without them the API answers `503` on `/api/push/key`, the bell
stays hidden and the calendar works as before. Generate a pair with:

```bash
erl -noshell -eval '{Pub, Priv} = crypto:generate_key(ecdh, prime256v1), Key = <<0:((32 - byte_size(Priv)) * 8), Priv/binary>>, io:format("VAPID_PUBLIC_KEY=~s~nVAPID_PRIVATE_KEY=~s~n", [base64:encode(Pub, #{mode => urlsafe, padding => false}), base64:encode(Key, #{mode => urlsafe, padding => false})]), halt().'
```

The private key is the 32-byte scalar, left-padded with zeros when Erlang returns a
shorter one. Keep the pair stable: push services refuse reminders to devices that
subscribed under another key.

## Develop

```bash
pnpm install
pnpm dev        # frontend on :5173, proxying /api to :8000
pnpm test       # vitest
pnpm lint       # oxlint  (pnpm lint:fix to autofix)
pnpm fmt        # oxfmt   (pnpm fmt:check to verify only)
pnpm build      # vue-tsc + vite build

cd backend
gleam test
gleam run       # api on :8000, match reminders off
VOLLEY_DB=/tmp/volley.sqlite gleam run   # reminders on too, with the VAPID keys set
```

Without a writable `VOLLEY_DB` (the default `/data` rarely exists on a dev machine) or
without the VAPID keys, the API logs why and serves the calendar with reminders off.

Requires Erlang/OTP 27 or newer (`gleam_json` uses the OTP `json` module).

## Deploy

Source lives at https://git.apoena.dev/julien/volley (mirrored to
https://github.com/jcalixte/volley). Pushes to `main` fire a webhook to
Coolify at https://platform.apoena.dev, which builds from `docker-compose.yml`: nginx
serves the built SPA and proxies `/api` to the Gleam container over the compose network,
so the API is never exposed directly. Neither container publishes a host port — Coolify's
proxy owns `:80` and routes to `web`.

`VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY` are set on the Coolify app; `docker-compose.yml`
passes them to the `api` container.

<!-- docs:start -->

## Documentation

- [CONTEXT.md](CONTEXT.md) — the project's vocabulary: club, championship, match, match reminder
- [Match reminders — design](docs/superpowers/specs/2026-11-29-match-reminders-design.md) — the decisions behind the 11:00 push reminders
- [Match reminders — plan](docs/superpowers/plans/2026-11-29-match-reminders.md) — task-by-task implementation plan

<!-- docs:end -->
