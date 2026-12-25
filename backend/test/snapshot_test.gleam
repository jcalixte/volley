import gleam/int
import gleam/option.{None, Some}
import volley/snapshot
import volley/store

pub fn load_returns_the_last_saved_body_test() {
  let assert Ok(db) = store.open(":memory:")
  snapshot.save(db, "calendar 0941410 2026/2027", "first", 100)
  snapshot.save(db, "calendar 0941410 2026/2027", "second", 200)

  assert snapshot.load(db, "calendar 0941410 2026/2027")
    == Some(#("second", 200))
  assert snapshot.load(db, "standings 0941410 2026/2027") == None
}

pub fn save_keeps_only_the_freshest_documents_test() {
  let assert Ok(db) = store.open(":memory:")
  save_from(db, 1, snapshot.capacity + 1)

  assert snapshot.load(db, "1") == None
  assert snapshot.load(db, "2") == Some(#("body", 2))
  assert snapshot.load(db, int.to_string(snapshot.capacity + 1))
    == Some(#("body", snapshot.capacity + 1))
}

fn save_from(db, n: Int, last: Int) -> Nil {
  case n > last {
    True -> Nil
    False -> {
      snapshot.save(db, int.to_string(n), "body", n)
      save_from(db, n + 1, last)
    }
  }
}
