# `std/utf8`

UTF-8 encoding, decoding, and validation over byte slices and strings.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func rune_len(r: int) int` — Returns the number of UTF-8 bytes required to encode r, or 0 if r is not a valid Unicode scalar.
- `func is_cont_val(b: int) bool` — Pure helper: true when b is a UTF-8 continuation byte (0x80..0xBF).
- `func is_start_val(b: int) bool` — Pure helper: true when b starts a UTF-8 sequence (not a continuation byte).
- `func enc2_b0(r: int) int` — Pure helper: lead byte of a 2-byte UTF-8 sequence for code point r (0x80..0x7FF).
- `func enc2_b1(r: int) int` — Pure helper: continuation byte of a 2-byte UTF-8 sequence.
- `func dec2(b0: int, b1: int) int` — Pure helper: reconstruct a 2-byte UTF-8 code point from its two bytes.
- `func enc3_b0(r: int) int` — Pure helper: lead and continuation bytes of a 3-byte UTF-8 sequence.
- `func enc3_b1(r: int) int`
- `func enc3_b2(r: int) int`
- `func dec3(b0: int, b1: int, b2: int) int` — Pure helper: reconstruct a 3-byte UTF-8 code point from its three bytes.
- `func enc4_b0(r: int) int` — Pure helper: lead and continuation bytes of a 4-byte UTF-8 sequence.
- `func enc4_b1(r: int) int`
- `func enc4_b2(r: int) int`
- `func enc4_b3(r: int) int`
- `func dec4(b0: int, b1: int, b2: int, b3: int) int` — Pure helper: reconstruct a 4-byte UTF-8 code point from its four bytes.
- `func rune_start(b: byte) bool` — Returns true when b is the start byte of a UTF-8 code point.
- `func encode_rune(r: int) (list<byte>, err)` — Encodes a Unicode scalar value r into 1..4 UTF-8 bytes, or returns an error when invalid.
- `func decode_rune(data: &list<byte>, pos: int) (int, int, err)` — Decodes one UTF-8 rune starting at pos in data, returning (rune, byte_width, err).
- `func valid(data: &list<byte>) bool` — Returns true when data consists entirely of valid UTF-8 sequences.
- `func valid_str(s: str) bool` — Returns true when string s is valid UTF-8.
- `func rune_count(data: &list<byte>) (int, err)` — Counts the number of UTF-8 runes in data, or returns an error on invalid UTF-8.
- `func decode_all(data: &list<byte>) (list<int>, err)` — Decodes every rune in data into a list of code points.
- `func encode_all(runes: &list<int>) (list<byte>, err)` — Encodes a list of Unicode scalar values into a UTF-8 byte sequence.

## Verified Laws
- `law rune_len_bounds` (L181)
- `law rune_len_boundaries` (L238)
- `law above_max_rune_len_zero` (L250)
- `law surrogate_rune_len_zero` (L262)
- `law negative_rune_len_zero` (L289)
- `law utf8_2byte_roundtrip_samples` (L301)
- `law utf8_3byte_roundtrip_samples` (L310)
- `law utf8_4byte_roundtrip_samples` (L319)
- `law start_and_cont_disjoint` (L328)
- `law start_and_cont_samples` (L340)
