//// Web push sender: RFC 8291 payload encryption (aes128gcm) and RFC 8292
//// VAPID authentication, on top of OTP `crypto`.

import gleam/bit_array
import gleam/crypto
import gleam/http
import gleam/http/request
import gleam/httpc
import gleam/int
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import gleam/uri

const vapid_subject = "https://volley.apoena.dev"

const record_size = 4096

const jwt_lifetime_seconds = 43_200

/// `public_key` is the 65-byte uncompressed P-256 point, `private_key` the
/// 32-byte scalar.
pub type Vapid {
  Vapid(public_key: BitArray, private_key: BitArray)
}

pub type Target {
  Target(endpoint: String, p256dh: BitArray, auth: BitArray)
}

pub type Outcome {
  Delivered
  /// The push service answered 404 or 410: the subscription is dead.
  Gone
  Failed(reason: String)
}

@external(erlang, "volley_ffi", "ecdh")
fn ecdh(peer_public: BitArray, own_private: BitArray) -> Result(BitArray, Nil)

@external(erlang, "volley_ffi", "generate_p256")
pub fn generate_p256() -> #(BitArray, BitArray)

/// An uncompressed P-256 point on the curve: what a push subscription must
/// carry, or every send to it fails in the key agreement.
pub fn valid_public_key(key: BitArray) -> Bool {
  case key {
    <<4, _:bytes-size(64)>> -> {
      let #(_, private) = generate_p256()
      result.is_ok(ecdh(key, private))
    }
    _ -> False
  }
}

@external(erlang, "volley_ffi", "aes128gcm")
fn aes128gcm(key: BitArray, nonce: BitArray, plain: BitArray) -> BitArray

@external(erlang, "volley_ffi", "hmac_sha256")
fn hmac_sha256(key: BitArray, data: BitArray) -> BitArray

@external(erlang, "volley_ffi", "es256_sign")
fn es256_sign(data: BitArray, private: BitArray) -> BitArray

@external(erlang, "volley_ffi", "getenv")
fn getenv(name: String) -> Result(String, Nil)

/// Reads `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY` (base64url, no padding).
pub fn vapid_from_env() -> Result(Vapid, Nil) {
  use public <- result.try(env_key("VAPID_PUBLIC_KEY", 65))
  use private <- result.try(env_key("VAPID_PRIVATE_KEY", 32))
  Ok(Vapid(public_key: public, private_key: private))
}

fn env_key(name: String, size: Int) -> Result(BitArray, Nil) {
  use text <- result.try(getenv(name))
  use key <- result.try(bit_array.base64_url_decode(string.trim(text)))
  case bit_array.byte_size(key) == size {
    True -> Ok(key)
    False -> Error(Nil)
  }
}

/// The full aes128gcm body (RFC 8188 header + one record) for `plaintext`.
/// Deterministic: the caller supplies the salt and the server key pair.
/// Fails when the subscriber's `p256dh` is not a valid P-256 point.
pub fn encrypt(
  plaintext: BitArray,
  target: Target,
  salt: BitArray,
  server_private: BitArray,
  server_public: BitArray,
) -> Result(BitArray, Nil) {
  // RFC 8291 §3.3-3.4
  use ecdh_secret <- result.map(ecdh(target.p256dh, server_private))
  let key_info = <<
    "WebPush: info":utf8,
    0,
    target.p256dh:bits,
    server_public:bits,
  >>
  let ikm = hkdf(target.auth, ecdh_secret, key_info, 32)
  let cek = hkdf(salt, ikm, <<"Content-Encoding: aes128gcm":utf8, 0>>, 16)
  let nonce = hkdf(salt, ikm, <<"Content-Encoding: nonce":utf8, 0>>, 12)

  // 0x02 delimits the last (and only) record, with no further padding.
  let record = aes128gcm(cek, nonce, <<plaintext:bits, 2>>)
  let id_length = bit_array.byte_size(server_public)
  <<
    salt:bits,
    record_size:size(32),
    id_length:size(8),
    server_public:bits,
    record:bits,
  >>
}

/// HKDF-SHA256 (RFC 5869) for outputs of at most one hash block.
fn hkdf(
  salt: BitArray,
  ikm: BitArray,
  info: BitArray,
  length: Int,
) -> BitArray {
  let prk = hmac_sha256(salt, ikm)
  let assert Ok(okm) =
    bit_array.slice(hmac_sha256(prk, <<info:bits, 1>>), 0, length)
  okm
}

/// A VAPID JWT (RFC 8292 §2) signed with ES256.
pub fn jwt(
  audience: String,
  subject: String,
  expires: Int,
  vapid: Vapid,
) -> String {
  let header = base64url(<<"{\"typ\":\"JWT\",\"alg\":\"ES256\"}":utf8>>)
  let claims =
    json.object([
      #("aud", json.string(audience)),
      #("exp", json.int(expires)),
      #("sub", json.string(subject)),
    ])
    |> json.to_string
    |> bit_array.from_string
    |> base64url
  let signing_input = header <> "." <> claims
  let signature =
    es256_sign(bit_array.from_string(signing_input), vapid.private_key)
  signing_input <> "." <> base64url(signature)
}

/// The origin of a push endpoint, used as the JWT `aud`.
pub fn audience(endpoint: String) -> String {
  case uri.parse(endpoint) {
    Ok(uri.Uri(scheme: Some(scheme), host: Some(host), port: port, ..)) ->
      scheme
      <> "://"
      <> host
      <> case port {
        Some(port) -> ":" <> int.to_string(port)
        None -> ""
      }
    _ -> endpoint
  }
}

pub fn send(target: Target, payload: String, vapid: Vapid) -> Outcome {
  let #(server_public, server_private) = generate_p256()
  case
    encrypt(
      bit_array.from_string(payload),
      target,
      crypto.strong_random_bytes(16),
      server_private,
      server_public,
    )
  {
    Error(Nil) -> Failed("invalid subscriber key")
    Ok(body) -> post(target, body, vapid)
  }
}

fn post(target: Target, body: BitArray, vapid: Vapid) -> Outcome {
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let token =
    jwt(
      audience(target.endpoint),
      vapid_subject,
      now + jwt_lifetime_seconds,
      vapid,
    )

  case request.to(target.endpoint) {
    Error(Nil) -> Failed("invalid endpoint " <> target.endpoint)
    Ok(req) -> {
      let req =
        req
        |> request.set_method(http.Post)
        |> request.set_header("content-encoding", "aes128gcm")
        |> request.set_header("ttl", "86400")
        |> request.set_header("urgency", "normal")
        |> request.set_header(
          "authorization",
          "vapid t=" <> token <> ", k=" <> base64url(vapid.public_key),
        )
        |> request.set_body(body)
      let config = httpc.configure() |> httpc.timeout(10_000)
      case httpc.dispatch_bits(config, req) {
        Error(error) -> Failed("transport error: " <> string.inspect(error))
        Ok(response) ->
          case response.status {
            status if status >= 200 && status < 300 -> Delivered
            404 | 410 -> Gone
            status ->
              Failed("push service returned HTTP " <> int.to_string(status))
          }
      }
    }
  }
}

fn base64url(bits: BitArray) -> String {
  bit_array.base64_url_encode(bits, False)
}
