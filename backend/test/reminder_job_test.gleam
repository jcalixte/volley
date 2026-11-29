import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/time/timestamp.{type Timestamp}
import sqlight
import volley/ffvb.{type Match, Match}
import volley/reminder
import volley/reminder_job.{Deps}
import volley/store.{Championships, Subscription, WholeClub}
import volley/webpush.{type Outcome, Delivered, Failed, Gone, Target}

// 1796378400 is 2026-12-04T10:00:00Z, a Friday: 11:00 in Paris (UTC+1).
fn at_eleven() -> Timestamp {
  timestamp.from_unix_seconds(1_796_378_400)
}

// 1796464800 is 2026-12-05T10:00:00Z: 11:00 in Paris the next day.
fn next_day_at_eleven() -> Timestamp {
  timestamp.from_unix_seconds(1_796_464_800)
}

// 1796378700 is 2026-12-04T10:05:00Z: 11:05 in Paris.
fn at_eleven_five() -> Timestamp {
  timestamp.from_unix_seconds(1_796_378_700)
}

// 1796378100 is 2026-12-04T09:55:00Z: 10:55 in Paris.
fn at_ten_fifty_five() -> Timestamp {
  timestamp.from_unix_seconds(1_796_378_100)
}

const whole_club = "https://fcm.googleapis.com/whole-club"

const juniors = "https://fcm.googleapis.com/juniors"

fn match() -> Match {
  Match(
    code: "2MB001",
    poule: "2MB",
    entity: "ABCCS",
    round: "01",
    date: "2026-12-05",
    time: "16:00",
    team: "VIE AU GRAND AIR DE ST MAUR",
    opponent: "PARIS VOLLEY CLUB",
    opponent_code: "0751234",
    at_home: True,
    venue: "BROSSOLETTE",
    sets: "",
    score: "",
    referees: [],
  )
}

fn subscription(
  endpoint: String,
  scope: store.Scope,
  season: String,
) -> store.Subscription {
  Subscription(
    target: Target(endpoint:, p256dh: <<1, 2, 3>>, auth: <<4, 5, 6>>),
    scope:,
    season:,
  )
}

fn database() -> sqlight.Connection {
  let assert Ok(db) = store.open(":memory:")
  let assert Ok(Nil) =
    store.upsert(db, subscription(whole_club, WholeClub, ffvb.season))
  let assert Ok(Nil) =
    store.upsert(db, subscription(juniors, Championships(["PFA"]), ffvb.season))
  db
}

/// Records every send and every forced refresh, and answers `outcome`.
fn deps(
  db: sqlight.Connection,
  sent: Subject(#(String, String)),
  forced: Subject(Nil),
  outcome: Outcome,
) -> reminder_job.Deps {
  Deps(
    db:,
    matches: fn(force) {
      case force {
        True -> process.send(forced, Nil)
        False -> Nil
      }
      [match()]
    },
    address: fn(_) { None },
    send: fn(target, payload) {
      process.send(sent, #(target.endpoint, payload))
      outcome
    },
  )
}

fn drain(subject: Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(message) -> [message, ..drain(subject)]
    Error(Nil) -> []
  }
}

pub fn in_window_test() {
  assert !reminder_job.in_window(659)
  assert reminder_job.in_window(660)
  assert reminder_job.in_window(1199)
  assert !reminder_job.in_window(1200)
}

pub fn job_sends_once_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()
  let deps = deps(db, sent, forced, Delivered)

  let #(summary, _) = reminder_job.tick(deps, at_eleven(), None)
  let payload = reminder.for_match(match(), None) |> reminder.to_json
  assert drain(sent) == [#(whole_club, payload)]
  assert summary == reminder_job.Summary(due: 1, sent: 1, gone: 0, failed: 0)

  let #(summary, _) = reminder_job.tick(deps, at_eleven_five(), None)
  assert drain(sent) == []
  assert summary == reminder_job.Summary(due: 0, sent: 0, gone: 0, failed: 0)
}

pub fn job_waits_until_eleven_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()

  let #(summary, _) =
    reminder_job.tick(
      deps(db, sent, forced, Delivered),
      at_ten_fifty_five(),
      None,
    )
  assert drain(sent) == []
  assert drain(forced) == []
  assert summary == reminder_job.Summary(due: 0, sent: 0, gone: 0, failed: 0)
}

pub fn job_forces_refresh_only_when_something_is_due_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()
  let deps = deps(db, sent, forced, Delivered)

  let #(_, refreshed_on) = reminder_job.tick(deps, at_eleven(), None)
  assert drain(forced) == [Nil]
  assert refreshed_on == Some("2026-12-04")

  reminder_job.tick(deps, at_eleven_five(), refreshed_on)
  assert drain(forced) == []
}

pub fn job_retries_after_transient_failure_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()

  let #(summary, refreshed_on) =
    reminder_job.tick(deps(db, sent, forced, Failed("500")), at_eleven(), None)
  assert summary == reminder_job.Summary(due: 1, sent: 0, gone: 0, failed: 1)
  let payload = reminder.for_match(match(), None) |> reminder.to_json
  assert drain(sent) == [#(whole_club, payload)]
  assert !store.was_sent(db, "2MB001", "2026-12-05", whole_club)
  assert store.find(db, whole_club) != None

  let #(summary, _) =
    reminder_job.tick(
      deps(db, sent, forced, Delivered),
      at_eleven_five(),
      refreshed_on,
    )
  assert summary == reminder_job.Summary(due: 1, sent: 1, gone: 0, failed: 0)
  assert drain(sent) == [#(whole_club, payload)]
  assert store.was_sent(db, "2MB001", "2026-12-05", whole_club)
}

pub fn job_forces_refresh_once_a_day_while_failing_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()
  let deps = deps(db, sent, forced, Failed("403"))

  let #(summary, refreshed_on) = reminder_job.tick(deps, at_eleven(), None)
  assert summary.failed == 1
  assert drain(forced) == [Nil]

  let #(summary, refreshed_on) =
    reminder_job.tick(deps, at_eleven_five(), refreshed_on)
  assert summary.failed == 1
  assert drain(forced) == []
  assert refreshed_on == Some("2026-12-04")

  // The next day, the subscriber is still unsent for a match on 2026-12-06.
  let next_day_deps =
    Deps(..deps, matches: fn(force) {
      case force {
        True -> process.send(forced, Nil)
        False -> Nil
      }
      [Match(..match(), code: "2MB002", date: "2026-12-06")]
    })
  let #(summary, refreshed_on) =
    reminder_job.tick(next_day_deps, next_day_at_eleven(), refreshed_on)
  assert summary.failed == 1
  assert drain(forced) == [Nil]
  assert refreshed_on == Some("2026-12-05")
}

pub fn job_deletes_gone_subscription_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()

  let #(summary, _) =
    reminder_job.tick(deps(db, sent, forced, Gone), at_eleven(), None)
  assert summary == reminder_job.Summary(due: 1, sent: 0, gone: 1, failed: 0)
  assert store.find(db, whole_club) == None
  assert store.find(db, juniors) != None
}

pub fn roll_season_test() {
  let db = database()
  let sent = process.new_subject()
  let forced = process.new_subject()

  reminder_job.roll_season(deps(db, sent, forced, Delivered), "2027/2028")

  let payload = reminder.season_over("2027/2028") |> reminder.to_json
  assert drain(sent) == [#(juniors, payload)]
  assert store.find(db, juniors) == None
  let assert Some(rolled) = store.find(db, whole_club)
  assert rolled.season == "2027/2028"
  assert rolled.scope == WholeClub
}
