import apoena/webpush as apoena
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Delete, Get, Post}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleam/uri
import sqlight
import volley/ffvb.{type Match}
import volley/incidents
import volley/paris
import volley/reminder
import volley/store.{type Subscription, Championships, Subscription, WholeClub}
import volley/webpush.{type Outcome, type Target, type Vapid, Target}
import wisp

/// Only the push services browsers use, so a subscription cannot aim the
/// server at an arbitrary host.
pub fn allowed_endpoint(endpoint: String) -> Bool {
  case uri.parse(endpoint) {
    Ok(uri.Uri(scheme: Some("https"), host: Some(host), port: port, ..)) ->
      port == None && allowed_host(host)
    _ -> False
  }
}

fn allowed_host(host: String) -> Bool {
  host == "fcm.googleapis.com"
  || host == "updates.push.services.mozilla.com"
  || string.ends_with(host, ".push.apple.com")
  || string.ends_with(host, ".notify.windows.com")
}

const max_endpoint_bytes = 1024

const max_body_bytes = 4096

pub fn decode_request(
  body: String,
  known: List(String),
  season: String,
) -> Result(Subscription, String) {
  let decoder = {
    use endpoint <- decode.field("endpoint", decode.string)
    use p256dh <- decode.subfield(["keys", "p256dh"], decode.string)
    use auth <- decode.subfield(["keys", "auth"], decode.string)
    use championships <- decode.field(
      "championships",
      decode.list(decode.string),
    )
    decode.success(#(endpoint, p256dh, auth, championships))
  }
  use #(endpoint, p256dh, auth, championships) <- result.try(
    json.parse(body, decoder) |> result.replace_error("invalid body"),
  )
  use <- guard(allowed_endpoint(endpoint), "endpoint not allowed")
  use <- guard(
    string.byte_size(endpoint) <= max_endpoint_bytes,
    "endpoint too long",
  )
  use _ <- result.try(
    apoena.subscription(endpoint:, p256dh:, auth:)
    |> result.map_error(subscription_error),
  )
  use p256dh <- result.try(key(p256dh))
  use auth <- result.try(key(auth))
  let keys = list.unique(championships)
  use <- guard(
    list.all(keys, fn(key) { key != "" && list.contains(known, key) }),
    "unknown championship",
  )
  let scope = case keys {
    [] -> WholeClub
    _ -> Championships(keys)
  }
  Ok(Subscription(target: Target(endpoint:, p256dh:, auth:), scope:, season:))
}

fn guard(
  ok: Bool,
  reason: String,
  next: fn() -> Result(a, String),
) -> Result(a, String) {
  case ok {
    True -> next()
    False -> Error(reason)
  }
}

fn subscription_error(error: apoena.SubscriptionError) -> String {
  case error {
    apoena.InvalidEndpoint -> "endpoint is not an https URL"
    apoena.InvalidP256dh -> "p256dh is not a P-256 point"
    apoena.InvalidAuth -> "auth is not a 16-byte secret"
  }
}

fn key(text: String) -> Result(BitArray, String) {
  bit_array.base64_url_decode(string.trim(text))
  |> result.replace_error("key is not base64url")
}

pub fn handle(
  req: wisp.Request,
  db: Option(sqlight.Connection),
  vapid: Option(Vapid),
  matches: fn() -> List(Match),
  send: fn(Target, String) -> Outcome,
) -> wisp.Response {
  case db, vapid {
    None, _ | _, None -> wisp.response(503)
    Some(db), Some(vapid) ->
      case wisp.path_segments(req), req.method {
        ["api", "push", "key"], Get -> public_key(vapid)
        ["api", "push", "subscription"], Get -> lookup(req, db)
        ["api", "push", "subscription"], Post ->
          subscribe(req, db, matches, send)
        ["api", "push", "subscription"], Delete -> unsubscribe(req, db)
        _, _ -> wisp.not_found()
      }
  }
}

fn public_key(vapid: Vapid) -> wisp.Response {
  json.object([
    #("key", json.string(webpush.public_key(vapid))),
  ])
  |> json.to_string
  |> wisp.json_response(200)
}

fn endpoint_param(
  req: wisp.Request,
  next: fn(String) -> wisp.Response,
) -> wisp.Response {
  case wisp.get_query(req) |> list.key_find("endpoint") {
    Ok(endpoint) if endpoint != "" -> next(endpoint)
    _ -> wisp.response(400)
  }
}

fn lookup(req: wisp.Request, db: sqlight.Connection) -> wisp.Response {
  use endpoint <- endpoint_param(req)
  case store.find(db, endpoint) {
    None -> wisp.not_found()
    Some(subscription) -> {
      let keys = case subscription.scope {
        WholeClub -> []
        Championships(keys) -> keys
      }
      json.object([#("championships", json.array(keys, json.string))])
      |> json.to_string
      |> wisp.json_response(200)
    }
  }
}

fn unsubscribe(req: wisp.Request, db: sqlight.Connection) -> wisp.Response {
  use endpoint <- endpoint_param(req)
  store.delete(db, endpoint)
  wisp.response(204)
}

fn subscribe(
  req: wisp.Request,
  db: sqlight.Connection,
  matches: fn() -> List(Match),
  send: fn(Target, String) -> Outcome,
) -> wisp.Response {
  use body <- wisp.require_string_body(wisp.set_max_body_size(
    req,
    max_body_bytes,
  ))
  let calendar = matches()
  let known = list.map(calendar, ffvb.competition_key) |> list.unique
  case decode_request(body, known, ffvb.season) {
    Error(_) -> wisp.response(400)
    Ok(subscription) ->
      case store.upsert(db, subscription) {
        Error(store.Full) -> {
          incidents.record(
            document: "push subscription",
            served: "refused",
            reason: "capacity reached",
          )
          wisp.response(503)
        }
        Error(store.Database(reason)) -> {
          wisp.log_error("push subscription: " <> reason)
          wisp.response(500)
        }
        Ok(Nil) -> {
          process.spawn_unlinked(fn() {
            confirm(db, subscription, calendar, send)
          })
          wisp.response(204)
        }
      }
  }
}

fn confirm(
  db: sqlight.Connection,
  subscription: Subscription,
  calendar: List(Match),
  send: fn(Target, String) -> Outcome,
) -> Nil {
  let #(today, _) = paris.local(timestamp.system_time())
  let label = fn(key) {
    case list.find(calendar, fn(m) { ffvb.competition_key(m) == key }) {
      Ok(match) -> ffvb.competition_label(match)
      Error(_) -> key
    }
  }
  let payload =
    reminder.confirmation(
      subscription.scope,
      label,
      next_due(calendar, subscription.scope, today),
    )
    |> reminder.to_json
  case send(subscription.target, payload) {
    webpush.Delivered -> Nil
    webpush.Gone -> store.delete(db, subscription.target.endpoint)
    webpush.Failed(reason) ->
      incidents.record(document: "push confirmation", served: "none", reason:)
  }
}

/// A match today already had its reminder window yesterday.
fn next_due(
  calendar: List(Match),
  scope: store.Scope,
  today: String,
) -> Option(Match) {
  calendar
  |> list.filter(fn(match) {
    match.sets == ""
    && match.opponent != ""
    && string.compare(match.date, today) == order.Gt
    && case scope {
      WholeClub -> True
      Championships(keys) -> list.contains(keys, ffvb.competition_key(match))
    }
  })
  |> list.sort(fn(a, b) {
    string.compare(a.date <> " " <> a.time, b.date <> " " <> b.time)
  })
  |> list.first
  |> option.from_result
}
