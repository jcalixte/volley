import gleam/int
import gleam/list
import gleam/order
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date, Date, TimeOfDay}
import gleam/time/duration
import gleam/time/timestamp.{type Timestamp}

const day_seconds = 86_400

pub fn offset_seconds(at: Timestamp) -> Int {
  let #(date, _) = timestamp.to_calendar(at, calendar.utc_offset)
  let summer_start = last_sunday_at_one_utc(date.year, calendar.March)
  let summer_end = last_sunday_at_one_utc(date.year, calendar.October)
  case timestamp.compare(at, summer_start), timestamp.compare(at, summer_end) {
    order.Lt, _ -> 3600
    _, order.Lt -> 7200
    _, _ -> 3600
  }
}

/// Paris date as `YYYY-MM-DD` and minutes since local midnight.
pub fn local(at: Timestamp) -> #(String, Int) {
  let offset = duration.seconds(offset_seconds(at))
  let #(date, time) = timestamp.to_calendar(at, offset)
  #(format(date), time.hours * 60 + time.minutes)
}

pub fn add_days(date: String, days: Int) -> String {
  let moved =
    timestamp.add(noon_utc(parse(date)), duration.seconds(days * day_seconds))
  let #(moved_date, _) = timestamp.to_calendar(moved, calendar.utc_offset)
  format(moved_date)
}

pub fn weekday(date: String) -> String {
  case weekday_index(parse(date)) {
    0 -> "lundi"
    1 -> "mardi"
    2 -> "mercredi"
    3 -> "jeudi"
    4 -> "vendredi"
    5 -> "samedi"
    _ -> "dimanche"
  }
}

// Monday is 0. 1970-01-01 was a Thursday.
fn weekday_index(date: Date) -> Int {
  let #(seconds, _) = timestamp.to_unix_seconds_and_nanoseconds(noon_utc(date))
  { seconds / day_seconds + 3 } % 7
}

// March and October both have 31 days.
fn last_sunday_at_one_utc(year: Int, month: calendar.Month) -> Timestamp {
  let last = Date(year, month, 31)
  let sunday =
    timestamp.add(
      noon_utc(last),
      duration.seconds(-{ { weekday_index(last) + 1 } % 7 } * day_seconds),
    )
  timestamp.add(sunday, duration.seconds(-11 * 3600))
}

fn noon_utc(date: Date) -> Timestamp {
  timestamp.from_calendar(date, TimeOfDay(12, 0, 0, 0), calendar.utc_offset)
}

fn parse(date: String) -> Date {
  let assert [year, month, day] =
    string.split(date, "-")
    |> list.map(fn(part) { int.parse(part) |> result.unwrap(0) })
  let assert Ok(month) = calendar.month_from_int(month)
  Date(year, month, day)
}

fn format(date: Date) -> String {
  int.to_string(date.year)
  <> "-"
  <> pad(calendar.month_to_int(date.month))
  <> "-"
  <> pad(date.day)
}

fn pad(value: Int) -> String {
  int.to_string(value) |> string.pad_start(2, "0")
}
