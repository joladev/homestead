import gleam/time/calendar
import gleam/time/duration
import gleam/time/timestamp
import homestead/date

pub fn a_date_is_the_day_and_short_month_test() {
  let assert Ok(late_evening) = timestamp.parse_rfc3339("2026-11-20T23:30:00Z")

  assert date.describe(late_evening, calendar.utc_offset) == "20 Nov"
  assert date.describe(late_evening, duration.hours(1)) == "21 Nov"
}

pub fn an_age_is_the_largest_whole_unit_test() {
  let now = timestamp.from_unix_seconds(1_000_000)
  let before = fn(seconds) { timestamp.from_unix_seconds(1_000_000 - seconds) }

  assert date.describe_age(before(30), now) == "just now"
  assert date.describe_age(before(60), now) == "1 minute ago"
  assert date.describe_age(before(26 * 3600), now) == "1 day ago"
  assert date.describe_age(before(3 * 86_400), now) == "3 days ago"
}
