import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/string
import gleam/time/calendar
import gleam/time/duration.{type Duration}
import gleam/time/timestamp.{type Timestamp}

pub fn describe(timestamp: Timestamp, offset: Duration) -> String {
  let #(date, _) = timestamp.to_calendar(timestamp, offset)

  int.to_string(date.day)
  <> " "
  <> string.slice(calendar.month_to_string(date.month), 0, 3)
}

pub fn describe_day(timestamp: Timestamp, offset: Duration) -> String {
  let #(date, _) = timestamp.to_calendar(timestamp, offset)

  describe(timestamp, offset) <> " " <> int.to_string(date.year)
}

pub fn describe_moment(timestamp: Timestamp, offset: Duration) -> String {
  describe(timestamp, offset) <> " " <> time_of_day(timestamp, offset)
}

pub fn describe_moment_with_year(
  timestamp: Timestamp,
  offset: Duration,
) -> String {
  let #(date, _) = timestamp.to_calendar(timestamp, offset)

  describe(timestamp, offset)
  <> " "
  <> int.to_string(date.year)
  <> " "
  <> time_of_day(timestamp, offset)
}

pub fn describe_age(since: Timestamp, now: Timestamp) -> String {
  case duration.approximate(timestamp.difference(since, now)) {
    #(_, duration.Nanosecond)
    | #(_, duration.Microsecond)
    | #(_, duration.Millisecond)
    | #(_, duration.Second) -> "just now"
    #(amount, duration.Minute) -> ago(amount, "minute")
    #(amount, duration.Hour) -> ago(amount, "hour")
    #(amount, duration.Day) -> ago(amount, "day")
    #(amount, duration.Week) -> ago(amount, "week")
    #(amount, duration.Month) -> ago(amount, "month")
    #(amount, duration.Year) -> ago(amount, "year")
  }
}

fn ago(amount: Int, unit: String) -> String {
  case amount {
    1 -> "1 " <> unit <> " ago"
    _ -> int.to_string(amount) <> " " <> unit <> "s ago"
  }
}

pub fn decoder() -> Decoder(Timestamp) {
  use text <- decode.then(decode.string)

  case timestamp.parse_rfc3339(text) {
    Ok(timestamp) -> decode.success(timestamp)
    Error(Nil) -> decode.failure(timestamp.from_unix_seconds(0), "Timestamp")
  }
}

fn time_of_day(timestamp: Timestamp, offset: Duration) -> String {
  let #(_, time) = timestamp.to_calendar(timestamp, offset)

  two_digits(time.hours) <> ":" <> two_digits(time.minutes)
}

fn two_digits(number: Int) -> String {
  string.pad_start(int.to_string(number), to: 2, with: "0")
}
