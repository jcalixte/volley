import apoena/webpush as apoena
import gleam/bit_array
import gleam/http
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import volley/ffvb.{Match}
import volley/push_api
import volley/store.{Championships, WholeClub}
import volley/webpush.{Failed}
import wisp/simulate

fn b64(bytes: Int) -> String {
  bit_array.base64_url_encode(<<0:size({ bytes * 8 })>>, False)
}

fn point() -> String {
  apoena.generate_vapid_keys().0
}

fn vapid() -> webpush.Vapid {
  let #(public, private) = apoena.generate_vapid_keys()
  let assert Ok(vapid) = webpush.vapid(public, private)
  vapid
}

fn body(
  endpoint: String,
  p256dh: Int,
  auth: Int,
  keys: List(String),
) -> String {
  let key = case p256dh {
    65 -> point()
    n -> b64(n)
  }
  body_with(endpoint, key, auth, keys)
}

fn body_with(
  endpoint: String,
  p256dh: String,
  auth: Int,
  keys: List(String),
) -> String {
  json.object([
    #("endpoint", json.string(endpoint)),
    #(
      "keys",
      json.object([
        #("p256dh", json.string(p256dh)),
        #("auth", json.string(b64(auth))),
      ]),
    ),
    #("championships", json.array(keys, json.string)),
  ])
  |> json.to_string
}

const endpoint = "https://fcm.googleapis.com/test"

pub fn allowed_endpoint_test() {
  assert push_api.allowed_endpoint("https://fcm.googleapis.com/fcm/send/x")
  assert push_api.allowed_endpoint(
    "https://updates.push.services.mozilla.com/wpush/v2/x",
  )
  assert push_api.allowed_endpoint("https://web.push.apple.com/x")
  assert push_api.allowed_endpoint(
    "https://wns2-db5p.notify.windows.com/w/?token=x",
  )
  assert !push_api.allowed_endpoint("http://fcm.googleapis.com/x")
  assert !push_api.allowed_endpoint("https://fcm.googleapis.com.evil.com/x")
  assert !push_api.allowed_endpoint("https://evilpush.apple.com/x")
  assert !push_api.allowed_endpoint("https://10.0.0.1/x")
  assert !push_api.allowed_endpoint("https://api:8000/x")
  assert !push_api.allowed_endpoint("not a url")
}

pub fn decode_request_test() {
  let known = ["2MB", "PFA"]
  let assert Ok(sub) =
    push_api.decode_request(body(endpoint, 65, 16, ["2MB"]), known, "2026/2027")
  assert sub.scope == Championships(["2MB"])
  assert sub.season == "2026/2027"
  assert sub.target.endpoint == endpoint

  let assert Ok(whole) =
    push_api.decode_request(body(endpoint, 65, 16, []), known, "s")
  assert whole.scope == WholeClub

  let assert Ok(deduped) =
    push_api.decode_request(
      body(endpoint, 65, 16, ["2MB", "2MB", "PFA"]),
      known,
      "s",
    )
  assert deduped.scope == Championships(["2MB", "PFA"])

  let rejected = fn(text) {
    assert push_api.decode_request(text, known, "s") |> result.is_error
  }
  rejected(body(endpoint, 64, 16, ["2MB"]))
  rejected(body(endpoint, 65, 15, ["2MB"]))
  rejected(body(endpoint, 65, 16, ["ZZZ"]))
  rejected(body(endpoint, 65, 16, [""]))
  rejected(body_with(endpoint, b64(65), 16, ["2MB"]))
  let off_curve = bit_array.base64_url_encode(<<4, 1:size(512)>>, False)
  rejected(body_with(endpoint, off_curve, 16, ["2MB"]))
  rejected(body(endpoint <> string.repeat("a", 1100), 65, 16, ["2MB"]))
  rejected(body("https://example.com/x", 65, 16, ["2MB"]))
  rejected("not json")
}

fn fixture() -> ffvb.Match {
  Match(
    code: "M1",
    poule: "2MB",
    entity: "ABCCS",
    round: "1",
    date: "2999-01-02",
    time: "15:00",
    team: "St Maur",
    opponent: "Rivals",
    opponent_code: "0123456",
    at_home: True,
    venue: "",
    sets: "",
    score: "",
    referees: [],
  )
}

pub fn handle_roundtrip_test() {
  let assert Ok(db) = store.open(":memory:")
  let vapid = vapid()
  let call = fn(request) {
    push_api.handle(
      request,
      Some(db),
      Some(vapid),
      fn() { [fixture()] },
      fn(_, _) { Failed("offline") },
    )
  }
  let url =
    "/api/push/subscription?endpoint="
    <> "https%3A%2F%2Ffcm.googleapis.com%2Ftest"

  let created =
    simulate.request(http.Post, "/api/push/subscription")
    |> simulate.string_body(body(endpoint, 65, 16, ["2MB"]))
    |> call
  assert created.status == 204

  let found = simulate.request(http.Get, url) |> call
  assert found.status == 200
  assert simulate.read_body(found) == "{\"championships\":[\"2MB\"]}"

  let deleted = simulate.request(http.Delete, url) |> call
  assert deleted.status == 204
  assert { simulate.request(http.Get, url) |> call }.status == 404

  let bad =
    simulate.request(http.Post, "/api/push/subscription")
    |> simulate.string_body("{}")
    |> call
  assert bad.status == 400

  let key = simulate.request(http.Get, "/api/push/key") |> call
  assert key.status == 200
  assert simulate.read_body(key)
    == "{\"key\":\"" <> webpush.public_key(vapid) <> "\"}"
}

pub fn handle_without_vapid_is_unavailable_test() {
  let assert Ok(db) = store.open(":memory:")
  let response =
    push_api.handle(
      simulate.request(http.Get, "/api/push/key"),
      Some(db),
      None,
      fn() { [] },
      fn(_, _) { Failed("offline") },
    )
  assert response.status == 503
}

pub fn handle_without_database_is_unavailable_test() {
  let response =
    push_api.handle(
      simulate.request(http.Get, "/api/push/key"),
      None,
      Some(vapid()),
      fn() { [] },
      fn(_, _) { Failed("offline") },
    )
  assert response.status == 503
}
