import gleam/dynamic/decode
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sqlight
import volley/webpush.{type Target, Target}

pub const capacity = 2000

pub type Scope {
  WholeClub
  Championships(keys: List(String))
}

pub type Subscription {
  Subscription(target: Target, scope: Scope, season: String)
}

pub type StoreError {
  Full
  Database(String)
}

const schema =
  "
CREATE TABLE IF NOT EXISTS subscriptions (
  endpoint TEXT PRIMARY KEY,
  p256dh BLOB NOT NULL,
  auth BLOB NOT NULL,
  scope TEXT NOT NULL,
  season TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sent_reminders (
  match_code TEXT,
  date TEXT,
  endpoint TEXT,
  PRIMARY KEY (match_code, date, endpoint)
);
CREATE TABLE IF NOT EXISTS snapshots (
  document TEXT PRIMARY KEY,
  body TEXT NOT NULL,
  fetched_at INTEGER NOT NULL
);
"

pub fn open(path: String) -> Result(sqlight.Connection, String) {
  use db <- result.try(
    sqlight.open(path) |> result.map_error(fn(e) { e.message }),
  )
  case sqlight.exec(schema, db) {
    Ok(Nil) -> Ok(db)
    Error(e) -> Error(e.message)
  }
}

fn scope_to_text(scope: Scope) -> String {
  case scope {
    WholeClub -> "*"
    Championships(keys) -> string.join(keys, ",")
  }
}

fn scope_from_text(text: String) -> Scope {
  case text {
    "*" -> WholeClub
    _ -> Championships(string.split(text, ","))
  }
}

fn row_decoder() -> decode.Decoder(Subscription) {
  use endpoint <- decode.field(0, decode.string)
  use p256dh <- decode.field(1, decode.bit_array)
  use auth <- decode.field(2, decode.bit_array)
  use scope <- decode.field(3, decode.string)
  use season <- decode.field(4, decode.string)
  decode.success(Subscription(
    target: Target(endpoint:, p256dh:, auth:),
    scope: scope_from_text(scope),
    season:,
  ))
}

const columns = "endpoint, p256dh, auth, scope, season"

fn count(db: sqlight.Connection) -> Int {
  sqlight.query(
    "SELECT COUNT(*) FROM subscriptions",
    on: db,
    with: [],
    expecting: decode.at([0], decode.int),
  )
  |> result.unwrap([])
  |> list.first
  |> result.unwrap(0)
}

pub fn upsert(
  db: sqlight.Connection,
  subscription: Subscription,
) -> Result(Nil, StoreError) {
  let is_new = find(db, subscription.target.endpoint) == None
  case is_new && count(db) >= capacity {
    True -> Error(Full)
    False ->
      sqlight.query("INSERT OR REPLACE INTO subscriptions (" <> columns <> ")
         VALUES (?, ?, ?, ?, ?)", on: db, with: [
        sqlight.text(subscription.target.endpoint),
        sqlight.blob(subscription.target.p256dh),
        sqlight.blob(subscription.target.auth),
        sqlight.text(scope_to_text(subscription.scope)),
        sqlight.text(subscription.season),
      ], expecting: decode.success(Nil))
      |> result.replace(Nil)
      |> result.map_error(fn(e) { Database(e.message) })
  }
}

fn select(
  db: sqlight.Connection,
  where where: String,
  with args: List(sqlight.Value),
) -> List(Subscription) {
  sqlight.query(
    "SELECT " <> columns <> " FROM subscriptions " <> where,
    on: db,
    with: args,
    expecting: row_decoder(),
  )
  |> result.unwrap([])
}

pub fn find(db: sqlight.Connection, endpoint: String) -> Option(Subscription) {
  case select(db, "WHERE endpoint = ?", [sqlight.text(endpoint)]) {
    [subscription, ..] -> Some(subscription)
    [] -> None
  }
}

pub fn delete(db: sqlight.Connection, endpoint: String) -> Nil {
  let _ =
    sqlight.query(
      "DELETE FROM subscriptions WHERE endpoint = ?",
      on: db,
      with: [sqlight.text(endpoint)],
      expecting: decode.success(Nil),
    )
  Nil
}

pub fn covering(
  db: sqlight.Connection,
  competition_key: String,
) -> List(Subscription) {
  select(
    db,
    "WHERE scope = '*' OR instr(',' || scope || ',', ',' || ? || ',') > 0",
    [sqlight.text(competition_key)],
  )
}

pub fn all(db: sqlight.Connection) -> List(Subscription) {
  select(db, "", [])
}

pub fn was_sent(
  db: sqlight.Connection,
  match_code: String,
  date: String,
  endpoint: String,
) -> Bool {
  sqlight.query(
    "SELECT 1 FROM sent_reminders
     WHERE match_code = ? AND date = ? AND endpoint = ?",
    on: db,
    with: [sqlight.text(match_code), sqlight.text(date), sqlight.text(endpoint)],
    expecting: decode.at([0], decode.int),
  )
  |> result.unwrap([])
  |> list.is_empty
  |> fn(empty) { !empty }
}

pub fn mark_sent(
  db: sqlight.Connection,
  match_code: String,
  date: String,
  endpoint: String,
) -> Nil {
  let _ =
    sqlight.query(
      "INSERT OR IGNORE INTO sent_reminders (match_code, date, endpoint)
       VALUES (?, ?, ?)",
      on: db,
      with: [
        sqlight.text(match_code),
        sqlight.text(date),
        sqlight.text(endpoint),
      ],
      expecting: decode.success(Nil),
    )
  Nil
}

pub fn prune_sent(db: sqlight.Connection, before: String) -> Nil {
  let _ =
    sqlight.query(
      "DELETE FROM sent_reminders WHERE date < ?",
      on: db,
      with: [sqlight.text(before)],
      expecting: decode.success(Nil),
    )
  Nil
}
