import gleam/bit_array
import gleam/string
import volley/webpush

@external(erlang, "volley_ffi", "generate_p256")
fn generate_p256() -> #(BitArray, BitArray)

@external(erlang, "volley_ffi", "es256_verify")
fn es256_verify(data: BitArray, signature: BitArray, public: BitArray) -> Bool

fn b64(text: String) -> BitArray {
  let assert Ok(bits) = bit_array.base64_url_decode(text)
  bits
}

// RFC 8291 §5 and Appendix A
pub fn encrypt_matches_rfc8291_example_test() {
  let target =
    webpush.Target(
      endpoint: "https://push.example.net/push/JzLQ3raZJfFBR0aqvOMsLrt54w4rJUsV",
      p256dh: b64(
        "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4",
      ),
      auth: b64("BTBZMqHH6r4Tts7J_aSIgg"),
    )
  let expected =
    b64(
      "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27ml"
      <> "mlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPT"
      <> "pK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN",
    )

  let assert Ok(body) =
    webpush.encrypt(
      <<"When I grow up, I want to be a watermelon":utf8>>,
      target,
      b64("DGv6ra1nlYgDCS1FRnbzlw"),
      b64("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"),
      b64(
        "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8",
      ),
    )

  let assert True = body == expected
}

pub fn jwt_verifies_with_public_key_test() {
  let #(public, private) = generate_p256()
  let vapid = webpush.Vapid(public_key: public, private_key: private)

  let token =
    webpush.jwt(
      "https://fcm.googleapis.com",
      "https://volley.apoena.dev",
      1_800_000_000,
      vapid,
    )

  let assert [header, claims, signature] = string.split(token, ".")
  let assert Ok("{\"typ\":\"JWT\",\"alg\":\"ES256\"}") =
    bit_array.to_string(b64(header))
  let assert Ok(claims_json) = bit_array.to_string(b64(claims))
  let assert True =
    string.contains(claims_json, "\"aud\":\"https://fcm.googleapis.com\"")
  let assert True = string.contains(claims_json, "\"exp\":1800000000")
  let assert True =
    string.contains(claims_json, "\"sub\":\"https://volley.apoena.dev\"")
  let signature = b64(signature)
  let assert 64 = bit_array.byte_size(signature)
  let assert True =
    es256_verify(<<header:utf8, ".":utf8, claims:utf8>>, signature, public)
}

pub fn audience_test() {
  let assert "https://fcm.googleapis.com" =
    webpush.audience("https://fcm.googleapis.com/fcm/send/abc")
}

pub fn vapid_from_env_without_keys_test() {
  let assert Error(Nil) = webpush.vapid_from_env()
}

pub fn send_with_invalid_subscriber_key_fails_test() {
  let #(public, private) = generate_p256()
  // 65 bytes in uncompressed form, but (1, 1) is not on P-256.
  let not_on_curve = <<4, 1:size(256), 1:size(256)>>
  let target =
    webpush.Target(
      endpoint: "https://127.0.0.1:1/never-reached",
      p256dh: not_on_curve,
      auth: <<0:size(128)>>,
    )

  let assert webpush.Failed("invalid subscriber key") =
    webpush.send(target, "{}", webpush.Vapid(public, private))
}
