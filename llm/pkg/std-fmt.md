# `std/fmt`

Text formatting, padding, indentation, integer radix helpers, and printing shortcuts.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func center_left_pad(len: int, width: int) int` — Pure helper: left-padding column count for centering text of length `len` in `width`.
- `func center_right_pad(len: int, width: int) int` — Pure helper: right-padding column count for centering text of length `len` in `width`.
- `func truncate_len(len: int, max_len: int) int` — Pure helper: clamped truncation target length.
- `func pad(text: str, width: int, fill: str) str` — Left-pads text to width bytes using fill (falling back to spaces for remainder).
- `func indent(message: str, width: int) str` — Indents every non-empty line of message by width spaces.
- `func center(text: str, width: int) str` — Centers text within width spaces.
- `func truncate(text: str, max_len: int) str` — Truncates text to at most max_len bytes.
- `func hex(n: int) str` — Formats an integer in lowercase hexadecimal.
- `func bin(n: int) str` — Formats an integer in binary.
- `func pad_int(n: int, width: int) str` — Formats an integer zero-padded to at least width characters.
- `func join_ints(sep: str, xs: &list<int>) str` — Joins a list of integers with sep.
- `func format_kv(pairs: list<(str, str)>) str` — Formats key/value pairs as "k1=v1, k2=v2".
- `func println(line: str) err` — Prints text followed by a newline to stdout.
- `func eprintln(line: str) err` — Prints text followed by a newline to stderr.

## Verified Laws
- `law center_right_pad_exact` (L127)
- `law center_pad_samples` (L141)
- `law center_pad_zero_when_narrow` (L150)
- `law truncate_len_bounds` (L164)
- `law truncate_len_idempotent` (L201)
- `law center_pad_zero_when_fit` (L224)
