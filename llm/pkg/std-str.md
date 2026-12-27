# `std/str`

String utilities and O(n) string Builder.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Builder` (L7): Linear-time string builder accumulating string chunks without O(n^2) concatenation.

## Functions
- `func join(separator: str, parts: list<str>) str` — Joins parts with separator placed between adjacent elements.
- `func ascii_lower_byte(b: int) int` — Pure helper: ASCII uppercase to lowercase byte value.
- `func ascii_upper_byte(b: int) int` — Pure helper: ASCII lowercase to uppercase byte value.
- `func clamp_pos(pos: int, length: int) int` — Pure helper: clamps string slice position into [0, length].
- `func pad_needed(current_len: int, width: int) int` — Pure helper: padding needed to reach width from current_len.
- `func builder() Builder` — Creates an empty string Builder.
- `func write(b: &mut Builder, text: str)` — Appends text to the Builder.
- `func newline() str` — Returns a single-character ASCII newline string (LF, 0x0A).
- `func cr() str` — Returns a single-character ASCII carriage return string (CR, 0x0D).
- `func tab() str` — Returns a single-character ASCII horizontal tab string (TAB, 0x09).
- `func write_line(b: &mut Builder, text: str)` — Appends text followed by a newline to the Builder.
- `func finish(b: Builder) str` — Consumes the Builder and returns the concatenated string in O(n) time.
- `func from_bytes(data: list<byte>) (str, err)` — Decodes UTF-8 bytes into a string, returning an error on invalid UTF-8.
- `func contains(text: str, needle: str) bool` — Returns true when text contains needle.
- `func starts_with(text: str, prefix: str) bool` — Returns true when text begins with prefix.
- `func ends_with(text: str, suffix: str) bool` — Returns true when text ends with suffix.
- `func index_of(text: str, needle: str) int` — Returns the first byte index of needle in text, or -1 if absent.
- `func last_index_of(text: str, needle: str) int` — Returns the last byte index of needle in text, or -1 if absent.
- `func count(text: str, needle: str) int` — Counts non-overlapping occurrences of needle in text.
- `func replace(text: str, old: str, replacement: str, max_count: int) str` — Replaces up to max_count non-overlapping occurrences of old with replacement (negative = all).
- `func replace_all(text: str, old: str, replacement: str) str` — Replaces every non-overlapping occurrence of old with replacement.
- `func trim(text: str) str` — Trims leading and trailing whitespace.
- `func trim_left(text: str) str` — Trims leading ASCII whitespace.
- `func trim_right(text: str) str` — Trims trailing ASCII whitespace.
- `func trim_prefix(text: str, prefix: str) str` — Removes prefix when present.
- `func trim_suffix(text: str, suffix: str) str` — Removes suffix when present.
- `func split(text: str, sep: str) list<str>` — Splits text by delimiter.
- `func split_lines(text: str) list<str>` — Splits text into lines on '\n', stripping optional trailing '\r'.
- `func fields(text: str) list<str>` — Splits text around runs of ASCII whitespace, omitting empty segments.
- `func to_lower(text: str) str` — Converts ASCII uppercase letters to lowercase.
- `func to_upper(text: str) str` — Converts ASCII lowercase letters to uppercase.
- `func repeat(text: str, n: int) str` — Repeats text n times.
- `func pad_left(text: str, width: int, fill: str) str` — Left-pads text with fill up to width bytes.
- `func pad_right(text: str, width: int, fill: str) str` — Right-pads text with fill up to width bytes.
- `func equal_fold(a: str, b: str) bool` — Case-insensitive ASCII string equality.

## Verified Laws
- `law ascii_lower_byte_on_upper` (L308)
- `law ascii_upper_byte_on_lower` (L325)
- `law ascii_case_byte_samples` (L342)
- `law ascii_lower_preserves_below_65` (L352)
- `law clamp_pos_nonneg` (L364)
- `law clamp_pos_idempotent` (L386)
- `law pad_needed_zero_when_fit` (L408)
- `law pad_needed_exact_diff` (L420)
