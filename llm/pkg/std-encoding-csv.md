# `std/encoding/csv`

RFC 4180 CSV reader and writer supporting quoted fields and escaped quotes.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_quote_byte(b: int, delim: int) bool` — Pure helper: returns true when a CSV field byte requires double-quoting.
- `func valid_delim(delim: int) bool` — Pure helper: validates delimiter byte (printable ASCII other than quote/CR/LF).
- `func parse(text: str) (list<list<str>>, err)` — Parses RFC 4180 CSV text using comma delimiter into a table of rows.
- `func parse_with_delim(text: str, delim: int) (list<list<str>>, err)` — Parses CSV text using a custom ASCII delimiter byte (e.g. 44 = ',', 9 = TAB).
- `func format_field(cell: str, delim: int) str`
- `func format(rows: &list<list<str>>) str` — Formats rows as RFC 4180 CSV text separated by ',' and LF newlines.

## Verified Laws
- `law comma_and_tab_valid_delims` (L123)
- `law quote_and_newline_always_need_quoting` (L131)
- `law delim_always_needs_quoting` (L138)
- `law plain_ascii_no_quote_comma` (L145)
