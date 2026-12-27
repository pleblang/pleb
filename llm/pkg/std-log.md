# `std/log`

Structured leveled logging to stderr.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `choice Level` (L7): Log severity level ordered from debug (0) to error_level (3).
- `struct Logger` (L15): Structured logger with minimum severity threshold and optional prefix.

## Functions
- `func level_rank(lvl: Level) int` — Pure helper: numeric rank of a severity level (0..3).
- `func level_name(lvl: Level) str` — Pure helper: canonical uppercase label of a severity level.
- `func should_log(min_lvl: Level, lvl: Level) bool` — Pure helper: true when an event at `lvl` passes a logger configured at `min_lvl`.
- `func default_logger() Logger` — Creates a default logger at info level with no prefix.
- `func new(min_level: Level, prefix: str) Logger` — Creates a logger with an explicit minimum level and prefix.
- `func format_entry(lvl: Level, prefix: str, message: str, fields: list<(str, str)>) str` — Formats a structured log line with optional key=value pairs.
- `func emit(logger: &Logger, lvl: Level, message: str, fields: list<(str, str)>) err` — Emits a log entry to stderr if lvl meets logger.min_level.
- `func log_debug(logger: &Logger, message: str) err` — Emits a DEBUG log entry.
- `func log_info(logger: &Logger, message: str) err` — Emits an INFO log entry.
- `func log_warn(logger: &Logger, message: str) err` — Emits a WARN log entry.
- `func log_error(logger: &Logger, message: str) err` — Emits an ERROR log entry.

## Verified Laws
- `law level_rank_bounds` (L93)
- `law should_log_reflexive` (L113)
- `law debug_allows_all_levels` (L133)
- `law error_always_passes_filter` (L153)
- `law should_log_transitive` (L173)
- `law level_order_strict` (L375)
