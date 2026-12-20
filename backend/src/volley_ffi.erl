-module(volley_ffi).
-export([pdf_text/1, getenv/1, rescue/1]).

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

getenv(Name) ->
    case os:getenv(unicode:characters_to_list(Name)) of
        false -> {error, nil};
        Value -> {ok, unicode:characters_to_binary(Value)}
    end.

%% A crash comes back as text instead of killing the calling loop.
rescue(Run) ->
    try {ok, Run()}
    catch Class:Reason:Stack ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p:~p ~p", [Class, Reason, Stack]))}
    end.
