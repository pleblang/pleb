# `std/encoding/json`

RFC 8259 JSON encoding, decoding, typed accessors, and pretty-printing.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_json_escape(b: int) bool` — Pure helper: classifies whether an ASCII byte requires escaping inside a JSON string.
- `func depth_delta(is_open: bool, is_close: bool) int` — Pure helper: nesting depth increment for opening/closing JSON container tokens.
- `func parse(text: str) (json, err)` — Parses RFC 8259 JSON text into a closed `json` choice value.
- `func stringify(value: json) (str, err)` — Serializes a `json` value into compact RFC 8259 JSON text.
- `func as_str(v: json) opt<str>` — Extracts a string payload from a `json` value.
- `func as_float(v: json) opt<float>` — Extracts a float payload from a `json` value.
- `func as_int(v: json) opt<int>` — Extracts a truncated integer payload from a `json.jnum` value.
- `func as_bool(v: json) opt<bool>` — Extracts a boolean payload from a `json` value.
- `func as_arr(v: json) opt<list<json>>` — Extracts an array payload from a `json` value.
- `func as_obj(v: json) opt<map<str, json>>` — Extracts an object map payload from a `json` value.
- `func obj_get(v: json, key: str) opt<json>` — Looks up a field on a `json.jobj` value.
- `func from_int(n: int) json` — Convenience helper: creates a `json.jnum` from an integer.
- `func stringify_sorted_obj(entries: map<str, json>) (str, err)` — Serializes a map<str, json> with deterministically sorted keys.

## Verified Laws
- `law json_escape_control_chars` (L129)
- `law json_escape_quote_and_backslash` (L146)
- `law depth_delta_bounds` (L154)
- `law depth_delta_balanced` (L175)
