# `std/bytes`

Byte-buffer builder and byte-slice utilities.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Buffer` (L8): Mutable byte buffer supporting amortized O(1) appends.

## Functions
- `func clamp_index(idx: int, length: int) int` — Pure helper: clamps an index into [0, length] when length >= 0.
- `func clamp_range(start: int, end: int, length: int) (int, int)` — Pure helper: computes clamped slice range (start, end) with 0 <= start <= end <= length.
- `func slice_len(start: int, end: int, length: int) int` — Pure helper: clamped slice length.
- `func repeat_total(unit_len: int, count: int) int` — Pure helper: repeat count clamped to >= 0.
- `func new() Buffer` — Creates an empty byte buffer.
- `func from_bytes(data: list<byte>) Buffer` — Creates a buffer initialized with bytes.
- `func from_str(text: str) Buffer` — Creates a buffer initialized with the UTF-8 bytes of text.
- `func len(buf: &Buffer) int` — Returns the number of bytes in the buffer.
- `func write_byte(buf: &mut Buffer, value: byte)` — Appends a single byte to the buffer.
- `func write_bytes(buf: &mut Buffer, chunk: &list<byte>)` — Appends all bytes from chunk to the buffer.
- `func write_str(buf: &mut Buffer, text: str)` — Appends the UTF-8 bytes of text to the buffer.
- `func reset(buf: &mut Buffer)` — Clears the buffer contents.
- `func into_bytes(buf: Buffer) list<byte>` — Consumes the buffer and returns its byte list.
- `func to_str(data: list<byte>) (str, err)` — Decodes a byte list into a UTF-8 string in O(n), returning an error on invalid UTF-8.
- `func equal(a: &list<byte>, b: &list<byte>) bool` — Returns true when a and b have the same length and identical bytes.
- `func compare(a: &list<byte>, b: &list<byte>) int` — Lexicographically compares a and b, returning -1, 0, or 1.
- `func has_prefix(data: &list<byte>, prefix: &list<byte>) bool` — Returns true when data begins with prefix.
- `func has_suffix(data: &list<byte>, suffix: &list<byte>) bool` — Returns true when data ends with suffix.
- `func index_of(haystack: &list<byte>, needle: &list<byte>) int` — Returns the first index of needle in haystack, or -1 if absent.
- `func contains(haystack: &list<byte>, needle: &list<byte>) bool` — Returns true when needle occurs anywhere inside haystack.
- `func slice(data: &list<byte>, start: int, end: int) list<byte>` — Returns the subslice data[start..end] clamped to valid bounds.
- `func concat(a: list<byte>, b: list<byte>) list<byte>` — Concatenates two byte lists.
- `func repeat(data: &list<byte>, count: int) list<byte>` — Repeats data count times (empty if count <= 0).
- `func join(sep: &list<byte>, parts: &list<list<byte>>) list<byte>` — Joins parts with sep between consecutive entries.
- `func split(data: &list<byte>, sep: &list<byte>) list<list<byte>>` — Splits data on every occurrence of sep.
- `func trim_space(data: &list<byte>) list<byte>` — Trims leading and trailing ASCII whitespace bytes.

## Verified Laws
- `law clamp_index_nonneg` (L261)
- `law clamp_index_le_length` (L283)
- `law clamp_index_idempotent` (L310)
- `law clamp_index_preserves_valid` (L333)
- `law slice_len_exact_in_bounds` (L362)
- `law slice_len_full` (L412)
- `law slice_len_empty_when_inverted` (L427)
- `law repeat_total_zero_on_nonpos` (L449)
