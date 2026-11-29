-module(volley_ffi).
-export([pdf_text/1, ecdh/2, generate_p256/0, aes128gcm/3, hmac_sha256/2,
         es256_sign/2, es256_verify/3, getenv/1, rescue/1]).

%% Inflates every Flate stream of a PDF and joins the ones that decode. Images
%% and fonts fail to inflate or hold no text operators, so they cost nothing.
pdf_text(Pdf) ->
    case re:run(Pdf, <<"stream\r?\n(.*?)\r?\nendstream">>,
                [global, dotall, {capture, all_but_first, binary}]) of
        {match, Streams} -> iolist_to_binary([inflate(S) || [S] <- Streams]);
        nomatch -> <<>>
    end.

inflate(Stream) ->
    try zlib:uncompress(Stream) catch _:_ -> <<>> end.

%% A stored subscriber key may be malformed or off the curve.
ecdh(PeerPublic, OwnPrivate) ->
    try {ok, crypto:compute_key(ecdh, PeerPublic, OwnPrivate, prime256v1)}
    catch _:_ -> {error, nil}
    end.

%% Public is the 65-byte uncompressed point, Private the 32-byte scalar.
generate_p256() ->
    {Public, Private} = crypto:generate_key(ecdh, prime256v1),
    {Public, left_pad(Private, 32)}.

aes128gcm(Key, Nonce, Plain) ->
    {Cipher, Tag} =
        crypto:crypto_one_time_aead(aes_128_gcm, Key, Nonce, Plain, <<>>, true),
    <<Cipher/binary, Tag/binary>>.

hmac_sha256(Key, Data) ->
    crypto:mac(hmac, sha256, Key, Data).

%% JWS (RFC 7518 §3.4) wants r and s as two raw 32-byte integers, not DER.
es256_sign(Data, Private) ->
    Der = crypto:sign(ecdsa, sha256, Data, [Private, prime256v1]),
    {'ECDSA-Sig-Value', R, S} = public_key:der_decode('ECDSA-Sig-Value', Der),
    <<R:256, S:256>>.

es256_verify(Data, <<R:256, S:256>>, Public) ->
    Der = public_key:der_encode('ECDSA-Sig-Value', {'ECDSA-Sig-Value', R, S}),
    crypto:verify(ecdsa, sha256, Data, Der, [Public, prime256v1]);
es256_verify(_, _, _) ->
    false.

getenv(Name) ->
    case os:getenv(unicode:characters_to_list(Name)) of
        false -> {error, nil};
        Value -> {ok, unicode:characters_to_binary(Value)}
    end.

left_pad(Bin, Size) when byte_size(Bin) >= Size -> Bin;
left_pad(Bin, Size) -> <<0:((Size - byte_size(Bin)) * 8), Bin/binary>>.

%% Runs a reminder tick; a crash comes back as text instead of killing the loop.
rescue(Run) ->
    try {ok, Run()}
    catch Class:Reason:Stack ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p:~p ~p", [Class, Reason, Stack]))}
    end.
