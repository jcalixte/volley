import apoena/webpush as apoena
import gleam/bit_array
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/string
import volley/webpush.{Delivered, Failed, Gone, Target}

fn vapid() -> webpush.Vapid {
  let #(public, private) = apoena.generate_vapid_keys()
  let assert Ok(vapid) = webpush.vapid(public, private)
  vapid
}

fn target() -> webpush.Target {
  let #(point, _) = apoena.generate_vapid_keys()
  let assert Ok(p256dh) = bit_array.base64_url_decode(point)
  Target(endpoint: "https://fcm.googleapis.com/fcm/send/x", p256dh:, auth: <<
    7:size(128),
  >>)
}

fn answering(
  status: Int,
) -> fn(Request(BitArray)) -> Result(Response(BitArray), String) {
  fn(_) { Ok(response.new(status) |> response.set_body(<<>>)) }
}

pub fn vapid_accepts_a_matching_key_pair_test() {
  let #(public, private) = apoena.generate_vapid_keys()
  let assert Ok(vapid) = webpush.vapid(public, private)
  assert webpush.public_key(vapid) == public
}

pub fn vapid_rejects_a_mismatched_key_pair_test() {
  let #(public, _) = apoena.generate_vapid_keys()
  let #(_, private) = apoena.generate_vapid_keys()
  let assert Error(Nil) = webpush.vapid(public, private)
}

pub fn vapid_from_env_without_keys_test() {
  let assert Error(Nil) = webpush.vapid_from_env()
}

pub fn deliver_posts_an_encrypted_message_to_the_endpoint_test() {
  let outcome =
    webpush.deliver(target(), "{}", vapid(), fn(req) {
      assert req.method == http.Post
      assert req.host == "fcm.googleapis.com"
      assert req.path == "/fcm/send/x"
      assert request.get_header(req, "content-encoding") == Ok("aes128gcm")
      let assert Ok("vapid t=" <> _) = request.get_header(req, "authorization")
      Ok(response.new(201) |> response.set_body(<<>>))
    })
  assert outcome == Delivered
}

pub fn deliver_maps_push_service_answers_test() {
  let send = fn(status) {
    webpush.deliver(target(), "{}", vapid(), answering(status))
  }
  assert send(200) == Delivered
  assert send(404) == Gone
  assert send(410) == Gone
  assert send(429) == Failed("push service returned HTTP 429")
  assert send(503) == Failed("push service returned HTTP 503")
  assert send(400) == Failed("push service returned HTTP 400")
}

pub fn deliver_reports_a_transport_error_test() {
  let outcome =
    webpush.deliver(target(), "{}", vapid(), fn(_) { Error("timeout") })
  assert outcome == Failed("transport error: timeout")
}

pub fn deliver_to_an_invalid_stored_subscription_is_gone_test() {
  let never = fn(_) { panic as "an invalid subscription must not be sent" }
  // 65 bytes in uncompressed form, but (1, 1) is not on P-256.
  let off_curve = Target(..target(), p256dh: <<4, 1:size(256), 1:size(256)>>)
  assert webpush.deliver(off_curve, "{}", vapid(), never) == Gone

  let short_auth = Target(..target(), auth: <<1, 2, 3>>)
  assert webpush.deliver(short_auth, "{}", vapid(), never) == Gone

  let plain_http = Target(..target(), endpoint: "http://fcm.googleapis.com/x")
  assert webpush.deliver(plain_http, "{}", vapid(), never) == Gone
}

pub fn deliver_refuses_an_oversized_payload_test() {
  let payload = string.repeat("a", apoena.max_payload_size + 1)
  let outcome = webpush.deliver(target(), payload, vapid(), answering(201))
  assert outcome == Failed("payload too large")
}
