//// The last good FFVB answer per document, raw, in volley.sqlite: the memory
//// cache dies with the container, and FFVB can stay down for weeks.

import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import sqlight

/// Anyone can ask for any club, so the table keeps only the freshest answers.
pub const capacity = 200

pub fn save(
  db: sqlight.Connection,
  document: String,
  body: String,
  fetched_at: Int,
) -> Nil {
  let _ =
    sqlight.query(
      "INSERT OR REPLACE INTO snapshots (document, body, fetched_at)
       VALUES (?, ?, ?)",
      on: db,
      with: [
        sqlight.text(document),
        sqlight.text(body),
        sqlight.int(fetched_at),
      ],
      expecting: decode.success(Nil),
    )
  let _ =
    sqlight.query(
      "DELETE FROM snapshots WHERE document NOT IN
       (SELECT document FROM snapshots ORDER BY fetched_at DESC LIMIT ?)",
      on: db,
      with: [sqlight.int(capacity)],
      expecting: decode.success(Nil),
    )
  Nil
}

pub fn load(
  db: sqlight.Connection,
  document: String,
) -> Option(#(String, Int)) {
  let row = {
    use body <- decode.field(0, decode.string)
    use fetched_at <- decode.field(1, decode.int)
    decode.success(#(body, fetched_at))
  }
  case
    sqlight.query(
      "SELECT body, fetched_at FROM snapshots WHERE document = ?",
      on: db,
      with: [sqlight.text(document)],
      expecting: row,
    )
  {
    Ok([found, ..]) -> Some(found)
    _ -> None
  }
}
