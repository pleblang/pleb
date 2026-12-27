# `std/encoding/base64`

RFC 4648 Base64 encoding and decoding (Standard, Raw, and URL-safe alphabets).

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func b64_char(v: int, url_safe: bool) int` — Pure helper: encodes a 6-bit value (0..63) in the standard Base64 alphabet.
- `func b64_val(b: int, url_safe: bool) int` — Pure helper: decodes a Base64 ASCII byte into 0..63, or -1 if invalid.
- `func encoded_len(n: int) int` — Pure helper: padded Base64 encoded length for n input bytes.
- `func encode_impl(data: &list<byte>, url_safe: bool, padded: bool) str`
- `func decode_impl(text: str, url_safe: bool, require_pad: bool) (list<byte>, err)`
- `func encode(data: &list<byte>) str` — Encodes bytes using standard RFC 4648 Base64 with '=' padding.
- `func decode(text: str) (list<byte>, err)` — Decodes standard RFC 4648 Base64 (requiring padding).
- `func encode_raw(data: &list<byte>) str` — Encodes bytes using standard Base64 without padding.
- `func decode_raw(text: str) (list<byte>, err)` — Decodes unpadded standard Base64.
- `func encode_url(data: &list<byte>) str` — Encodes bytes using URL-safe Base64 ('-' and '_') with padding.
- `func decode_url(text: str) (list<byte>, err)` — Decodes URL-safe Base64 (padded or unpadded).
- `func encode_raw_url(data: &list<byte>) str` — Encodes bytes using unpadded URL-safe Base64.

## Verified Laws
- `law b64_std_roundtrip_samples` (L157)
- `law b64_url_roundtrip_samples` (L171)
- `law b64_rejects_invalid_chars` (L180)
- `law encoded_len_nonpos_zero` (L188)
- `law encoded_len_samples` (L200)
- `law b64_std_special_chars` (L208)
