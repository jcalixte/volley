import gleam/time/timestamp
import volley/paris

pub fn winter_offset_test() {
  // 2026-12-05T10:00:00Z
  let assert #("2026-12-05", 660) =
    paris.local(timestamp.from_unix_seconds(1_796_464_800))
}

pub fn dst_starts_on_last_sunday_of_march_test() {
  // 2027-03-28T00:59:59Z is still winter, 01:00:00Z is summer
  let assert 3600 =
    paris.offset_seconds(timestamp.from_unix_seconds(1_806_195_599))
  let assert 7200 =
    paris.offset_seconds(timestamp.from_unix_seconds(1_806_195_600))
  // 09:00Z on that Sunday is 11:00 in Paris
  let assert #("2027-03-28", 660) =
    paris.local(timestamp.from_unix_seconds(1_806_224_400))
}

pub fn dst_ends_on_last_sunday_of_october_test() {
  // 2026-10-25T00:59:59Z summer, 01:00:00Z winter
  let assert 7200 =
    paris.offset_seconds(timestamp.from_unix_seconds(1_792_889_999))
  let assert 3600 =
    paris.offset_seconds(timestamp.from_unix_seconds(1_792_890_000))
}

pub fn add_days_crosses_month_and_year_test() {
  let assert "2027-01-01" = paris.add_days("2026-12-31", 1)
  let assert "2027-03-01" = paris.add_days("2027-02-28", 1)
}

pub fn weekday_test() {
  let assert "samedi" = paris.weekday("2026-11-28")
  let assert "vendredi" = paris.weekday("2027-01-01")
}
