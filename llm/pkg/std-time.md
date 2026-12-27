# `std/time`

Wall-clock time, monotonic instants, durations, RFC 3339 calendar formatting, and periodic tickers.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Instant` (L8): Monotonic timestamp in nanoseconds, immune to wall-clock jumps.
- `struct DateTime` (L13): Civil UTC date and time broken down into calendar components.
- `struct Ticker` (L24): Periodic monotonic ticker firing at fixed intervals.

## Functions
- `func now() (int, err)` — Returns the current Unix wall-clock timestamp in whole seconds.
- `func now_ns() (int, err)` — Returns the current Unix wall-clock timestamp in nanoseconds.
- `func monotonic_ns() (int, err)` — Returns the current monotonic clock reading in nanoseconds.
- `func dur(amount: int, kind: unit) Duration` — Constructs a Duration from an amount and time unit.
- `func sleep(duration: Duration) err` — Sleeps for the specified Duration.
- `func ms(amount: int) Duration` — Convenience helper: milliseconds Duration.
- `func secs(amount: int) Duration` — Convenience helper: seconds Duration.
- `func instant_now() (Instant, err)` — Captures the current monotonic Instant.
- `func elapsed_ns(earlier: int, later: int) int` — Pure helper: non-negative elapsed nanoseconds between two monotonic readings.
- `func since(later: Instant, earlier: Instant) Duration` — Returns the non-negative Duration from earlier to later.
- `func elapsed(start: Instant) (Duration, err)` — Returns the Duration elapsed since start.
- `func is_leap_year(year: int) bool` — Pure helper: returns true when year is a proleptic Gregorian leap year.
- `func days_in_month(year: int, month: int) int` — Pure helper: returns the number of days in (year, month), or 0 for invalid month.
- `func valid_hms(hour: int, minute: int, second: int) bool` — Pure helper: validates basic civil calendar component ranges.
- `func floor_div(a: int, d: int) int` — Floor division by positive divisor d (Euclidean floor).
- `func from_unix(sec: int) DateTime` — Converts Unix seconds since 1970-01-01T00:00:00Z into UTC DateTime (Howard Hinnant algorithm).
- `func to_unix(dt: DateTime) int` — Converts a UTC DateTime into Unix seconds since 1970-01-01T00:00:00Z.
- `func pad2(n: int) str`
- `func pad4(n: int) str`
- `func format_rfc3339(dt: DateTime) str` — Formats a UTC DateTime in RFC 3339 format ("YYYY-MM-DDTHH:MM:SSZ").
- `func parse_rfc3339(text: str) (DateTime, err)` — Parses an RFC 3339 UTC timestamp ("YYYY-MM-DDTHH:MM:SSZ").
- `func ticker_new(interval_ns: int) (Ticker, err)` — Creates a periodic monotonic Ticker with a strictly positive interval in nanoseconds.
- `func ticker_wait(t: &mut Ticker) err` — Waits until the next ticker deadline and advances the schedule.

## Verified Laws
- `law leap_year_div_400` (L233)
- `law century_non_leap` (L240)
- `law days_in_month_bounds` (L247)
- `law feb_leap_vs_common` (L260)
- `law elapsed_ns_exact` (L267)
- `law elapsed_ns_same_is_zero` (L279)
- `law elapsed_ns_additive_samples` (L286)
- `law valid_hms_boundaries` (L295)
