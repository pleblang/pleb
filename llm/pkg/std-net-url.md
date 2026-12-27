# `std/net/url`

RFC 3986 URL parsing, percent-encoding, query string codecs, and serialization.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Url` (L11): Parsed URL components.

## Functions
- `func is_unreserved(b: int) bool` — Pure helper: returns true when ASCII byte b is an RFC 3986 unreserved character.
- `func default_port(scheme: str) int` — Pure helper: returns default port for well-known schemes (80 for http, 443 for https, 0 otherwise).
- `func encoded_byte_width(b: int) int` — Pure helper: percent-encoded output length of a single byte (1 if unreserved, 3 if escaped).
- `func escape(text: str) str` — Percent-encodes text according to RFC 3986 (leaving unreserved characters untouched).
- `func unescape_mode(text: str, query_mode: bool) (str, err)` — Decodes a percent-encoded string (also converting '+' to space when query_mode is true).
- `func unescape(text: str) (str, err)` — Decodes an RFC 3986 percent-encoded string.
- `func parse(raw: str) (Url, err)` — Parses an HTTP/HTTPS or relative URL into a Url struct.
- `func format(u: &Url) str` — Serializes a Url struct back into canonical URL string form.
- `func parse_query(query: str) (map<str, str>, err)` — Parses an application/x-www-form-urlencoded query string into a key->value map.
- `func encode_query(params: &map<str, str>) str` — Deterministically encodes a query parameter map in sorted key order.

## Verified Laws
- `law default_ports_standard` (L190)
- `law unreserved_alpha_digits` (L197)
- `law unreserved_symbols_and_reserved` (L205)
- `law encoded_byte_width_bounds` (L213)
- `law encoded_byte_width_samples` (L225)
- `law encoded_byte_width_ge_one` (L232)
