import gleam/int
import gleam/list
import gleam/option.{None, Some}
import sqlight
import volley/store.{Championships, Subscription, WholeClub}
import volley/webpush.{Target}

fn memory() -> sqlight.Connection {
  let assert Ok(db) = store.open(":memory:")
  db
}

fn sub(endpoint: String, scope: store.Scope) -> store.Subscription {
  Subscription(
    target: Target(endpoint: endpoint, p256dh: <<1, 2, 3>>, auth: <<4, 5>>),
    scope: scope,
    season: "2026",
  )
}

pub fn upsert_then_find_test() {
  let db = memory()
  let whole = sub("https://a.example/1", WholeClub)
  let some = sub("https://a.example/2", Championships(["2MB", "PFA"]))
  assert store.upsert(db, whole) == Ok(Nil)
  assert store.upsert(db, some) == Ok(Nil)
  assert store.find(db, "https://a.example/1") == Some(whole)
  assert store.find(db, "https://a.example/2") == Some(some)
  assert store.find(db, "https://a.example/3") == None
}

pub fn upsert_replaces_keys_test() {
  let db = memory()
  let first = sub("https://a.example/1", WholeClub)
  let second =
    Subscription(..first, target: Target(..first.target, p256dh: <<9, 9>>))
  let assert Ok(Nil) = store.upsert(db, first)
  let assert Ok(Nil) = store.upsert(db, second)
  assert store.find(db, "https://a.example/1") == Some(second)
  assert list.length(store.all(db)) == 1
}

pub fn capacity_rejects_new_endpoint_only_test() {
  let db = memory()
  let assert Ok(Nil) = sqlight.exec("BEGIN", db)
  list.repeat(Nil, store.capacity)
  |> list.index_map(fn(_, i) { i })
  |> list.each(fn(i) {
    let assert Ok(Nil) =
      store.upsert(db, sub("https://a.example/" <> int.to_string(i), WholeClub))
  })
  let assert Ok(Nil) = sqlight.exec("COMMIT", db)
  assert store.upsert(db, sub("https://a.example/new", WholeClub))
    == Error(store.Full)
  assert store.upsert(db, sub("https://a.example/1", WholeClub)) == Ok(Nil)
}

pub fn covering_test() {
  let db = memory()
  let a = sub("https://a.example/a", WholeClub)
  let b = sub("https://a.example/b", Championships(["2MB"]))
  let c = sub("https://a.example/c", Championships(["PFA"]))
  let assert Ok(Nil) = store.upsert(db, a)
  let assert Ok(Nil) = store.upsert(db, b)
  let assert Ok(Nil) = store.upsert(db, c)
  let found = store.covering(db, "2MB")
  assert list.length(found) == 2
  assert list.contains(found, a)
  assert list.contains(found, b)
}

pub fn sent_log_test() {
  let db = memory()
  let e = "https://a.example/1"
  assert !store.was_sent(db, "M1", "2026-11-30", e)
  store.mark_sent(db, "M1", "2026-11-30", e)
  store.mark_sent(db, "M1", "2026-11-30", e)
  assert store.was_sent(db, "M1", "2026-11-30", e)
  store.mark_sent(db, "M2", "2026-12-01", e)
  store.prune_sent(db, "2026-12-01")
  assert !store.was_sent(db, "M1", "2026-11-30", e)
  assert store.was_sent(db, "M2", "2026-12-01", e)
}
