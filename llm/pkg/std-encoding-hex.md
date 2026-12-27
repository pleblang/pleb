# `std/encoding/hex`

RFC 4648 hexadecimal encoding and decoding.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func nibble_to_hex(n: int) int` — Pure helper: encodes a 4-bit nibble (0..15) into lowercase ASCII hex byte, or 63 on invalid.
- `func hex_to_nibble(b: int) int` — Pure helper: decodes an ASCII hex byte into 0..15, or -1 if invalid.
- `func encoded_len(n: int) int` — Pure helper: expected encoded byte length for n input bytes.
- `func decoded_len(n: int) int` — Pure helper: expected decoded byte length for n hex chars (or -1 if odd/negative).
- `func encode(data: &list<byte>) str` — Encodes raw bytes to a lowercase hexadecimal string.
- `func encode_str(text: str) str` — Encodes a UTF-8 string's bytes to lowercase hexadecimal.
- `func decode(text: str) (list<byte>, err)` — Decodes a hexadecimal string (uppercase or lowercase) into raw bytes.

## Verified Laws
- `law nibble_roundtrip_all` (L77)
- `law hex_upper_lower_agree` (L86)
- `law hex_rejects_non_hex` (L94)
- `law encoded_len_nonpos_zero` (L102)
- `law decoded_len_odd_invalid` (L114)
- `law encoded_decoded_len_samples` (L131)
