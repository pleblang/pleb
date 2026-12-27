# `std/encoding/toml`

TOML parser and serializer supporting tables, strings, ints, bools, arrays, and inline tables.

Verified laws (Lean 4.34.0 replayed): **5**

## Types
- `choice Value` (L9): A typed TOML value.
- `struct Document` (L18): Parsed TOML document mapping "[section]" -> (key -> Value). Root keys live under section "".
- `choice ValueKind` (L23): Pure value kind tag (map-free for total proof verification).

## Functions
- `func is_bare_key_byte(b: int) bool` — Pure helper: returns true when ASCII byte is allowed in a bare TOML key.
- `func is_scalar_kind(k: ValueKind) bool` — Pure helper: classifies whether a ValueKind is scalar (str, int, bool).
- `func kind_name(k: ValueKind) str` — Pure helper: canonical name of a ValueKind.
- `func is_scalar(v: Value) bool` — Pure helper: classifies whether a Value is a scalar (string, int, bool).
- `func value_kind(v: Value) str` — Pure helper: kind tag string of a TOML Value.
- `func strip_comment(line: str) str`
- `func split_top_level(text: str, sep_byte: int) list<str>`
- `func parse_key(raw: str) (str, err)`
- `func parse_value(raw: str) (Value, err)`
- `func parse(source: str) (Document, err)` — Parses a TOML document into sections and typed Values.
- `func get_str(doc: &Document, section: str, key: str) opt<str>` — Looks up a string value in section/key.
- `func get_int(doc: &Document, section: str, key: str) opt<int>` — Looks up an integer value in section/key.
- `func get_bool(doc: &Document, section: str, key: str) opt<bool>` — Looks up a boolean value in section/key.
- `func get_table(doc: &Document, section: str, key: str) opt<map<str, str>>` — Looks up an inline table value in section/key.
- `func section(doc: &Document, name: str) map<str, Value>` — Returns the sorted section map for section (or empty map if absent).
- `func format_key(k: str) str`
- `func format_tarr(xs: list<str>) str`
- `func format_ttable(m: map<str, str>) str`
- `func format_value(v: Value) str`
- `func stringify(doc: &Document) str` — Serializes a TOML Document deterministically with sorted sections and keys.

## Verified Laws
- `law bare_key_chars_valid` (L391)
- `law scalar_classification_str_int_bool` (L400)
- `law non_scalar_classification` (L408)
- `law value_kind_tags` (L415)
- `law value_kind_total` (L426)
