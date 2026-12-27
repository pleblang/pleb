# `std/json`

## Types
- `struct JsonToken` (L5): 
- `struct JsonFrame` (L10): 
- `choice JsonWork` (L18): 
- `struct JsonPieces` (L23): 

## Functions
- `func push_value(frame: JsonFrame, value: json) (JsonFrame, err)` — Token kinds are scalar, [, ], {, }, :, and comma, numbered from zero.
- `func punctuation(frame: JsonFrame, kind: int) (JsonFrame, err)`
- `func finish(frame: JsonFrame, kind: int) (json, err)`
- `func parse(text: str) (json, err)`
- `func array_pieces(values: list<json>) (JsonPieces, err)`
- `func object_pieces(entries: map<str, json>) (JsonPieces, err)`
- `func scalar_pieces(value: json) (JsonPieces, err)`
- `func value_pieces(value: json) (JsonPieces, err)`
- `func expand(work: JsonWork) (JsonPieces, err)`
- `func stringify(value: json) (str, err)`
