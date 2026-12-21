FROM ghcr.io/gleam-lang/gleam:v1.19.2-erlang-alpine AS build
# esqlite compiles its SQLite NIF from C.
RUN apk add --no-cache build-base
WORKDIR /app
# Dependencies compile in a layer keyed on the manifest alone, so a source change reuses it:
# esqlite builds the SQLite C amalgamation, over a minute on the deploy host.
# Drop the stub's build too: COPY keeps the checkout's older mtimes, so gleam would keep it.
COPY gleam.toml manifest.toml ./
RUN mkdir src && echo 'pub fn main() { Nil }' > src/volley.gleam && gleam build \
  && rm -rf src build/dev/erlang/volley
COPY . .
RUN gleam build
# `gleam export erlang-shipment` always recompiles every dependency from scratch, so ship the
# build above instead, laid out like a shipment (dev-only packages included).
RUN set -e; mkdir /shipment; cd build/dev/erlang; for ebin in */ebin; do \
      p=${ebin%/ebin}; mkdir /shipment/$p; cp -r $ebin /shipment/$p/; \
      if [ -d $p/priv ]; then cp -r $p/priv /shipment/$p/; fi; \
    done

# Same OTP major as the build image — BEAM files are not backwards compatible.
FROM erlang:29-alpine
# httpc verifies TLS against the OS trust store from OTP 26 on; without these
# the call to ffvbbeach.org fails handshake instead of returning the calendar.
RUN apk add --no-cache ca-certificates && update-ca-certificates
WORKDIR /app
COPY --from=build /shipment ./
EXPOSE 8000
# Sized for an idle app on a shared host: one scheduler, one dirty CPU and one dirty IO thread,
# no busy waiting, the minimal allocator profile. About 20% less memory (server ADR 0002).
ENV ERL_FLAGS="+S 1:1 +SDcpu 1:1 +SDio 1 +A 1 +sbwt none +sbwtdcpu none +sbwtdio none +Mea min"
# What the entrypoint.sh of `gleam export erlang-shipment` runs.
ENTRYPOINT ["sh", "-c", "exec erl -pa /app/*/ebin -eval 'volley@@main:run(volley)' -noshell"]
