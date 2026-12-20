//// Sends Web Push messages through `apoena/webpush`, keeping the outcome to
//// the three cases the callers act on.

import apoena/webpush
import gleam/bit_array
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/httpc
import gleam/int
import gleam/result
import gleam/string
import gleam/time/timestamp

const vapid_subject = "https://volley.apoena.dev"

pub type Vapid =
  webpush.Vapid

/// The keys are the raw bytes stored for the subscription: a 65-byte P-256
/// point and a 16-byte auth secret.
pub type Target {
  Target(endpoint: String, p256dh: BitArray, auth: BitArray)
}

pub type Outcome {
  Delivered
  Gone
  Failed(reason: String)
}

@external(erlang, "volley_ffi", "getenv")
fn getenv(name: String) -> Result(String, Nil)

pub fn vapid_from_env() -> Result(Vapid, Nil) {
  use public <- result.try(getenv("VAPID_PUBLIC_KEY"))
  use private <- result.try(getenv("VAPID_PRIVATE_KEY"))
  vapid(public, private)
}

pub fn vapid(public_key: String, private_key: String) -> Result(Vapid, Nil) {
  webpush.vapid(public_key:, private_key:, subject: vapid_subject)
  |> result.replace_error(Nil)
}

/// Unpadded base64url, the `applicationServerKey` browsers subscribe with.
pub fn public_key(vapid: Vapid) -> String {
  webpush.vapid_public_key(vapid)
}

pub fn send(target: Target, payload: String, vapid: Vapid) -> Outcome {
  let config = httpc.configure() |> httpc.timeout(10_000)
  deliver(target, payload, vapid, fn(req) {
    httpc.dispatch_bits(config, req) |> result.map_error(string.inspect)
  })
}

pub fn deliver(
  target: Target,
  payload: String,
  vapid: Vapid,
  dispatch: fn(Request(BitArray)) -> Result(Response(BitArray), String),
) -> Outcome {
  case subscription(target) {
    // The caller deletes it: no send to it can ever succeed.
    Error(_) -> Gone
    Ok(subscription) -> {
      let #(now, _) =
        timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
      case
        webpush.request(
          to: subscription,
          payload: bit_array.from_string(payload),
          vapid:,
          options: webpush.options(),
          now:,
        )
      {
        Error(webpush.PayloadTooLarge) -> Failed("payload too large")
        Error(webpush.InvalidTopic) -> Failed("invalid topic")
        Ok(req) ->
          case dispatch(req) {
            Error(reason) -> Failed("transport error: " <> reason)
            Ok(response) -> outcome(response)
          }
      }
    }
  }
}

fn subscription(
  target: Target,
) -> Result(webpush.Subscription, webpush.SubscriptionError) {
  webpush.subscription(
    endpoint: target.endpoint,
    p256dh: bit_array.base64_url_encode(target.p256dh, False),
    auth: bit_array.base64_url_encode(target.auth, False),
  )
}

fn outcome(response: Response(BitArray)) -> Outcome {
  case webpush.outcome(response) {
    webpush.Delivered -> Delivered
    webpush.Gone -> Gone
    webpush.Retry(status:, ..) | webpush.Rejected(status:) ->
      Failed("push service returned HTTP " <> int.to_string(status))
  }
}
