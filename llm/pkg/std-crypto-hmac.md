# `std/crypto/hmac`

RFC 2104 / RFC 4231 HMAC-SHA256, HMAC-SHA512, constant-time compare, and RFC 5869 HKDF.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func ipad_byte() int` — Pure helper: RFC 2104 ipad (0x36) and opad (0x5c) pad bytes.
- `func opad_byte() int`
- `func valid_hkdf_sha256_len(length: int) bool` — Pure helper: validates HKDF-SHA256 output length (0 <= L <= 255 * 32 = 8160).
- `func hkdf_sha256_blocks(length: int) int` — Pure helper: number of HKDF blocks ceil(L / 32).
- `func equal(a: &list<byte>, b: &list<byte>) bool` — Constant-time equality comparison of two byte slices (prevents MAC timing side-channels).
- `func sum_sha256(key: &list<byte>, message: &list<byte>) list<byte>` — Computes the 32-byte RFC 2104 HMAC-SHA256 MAC of message under key.
- `func hex_sha256(key: &list<byte>, message: &list<byte>) str` — Computes HMAC-SHA256 as a 64-character lowercase hexadecimal string.
- `func sum_sha512(key: &list<byte>, message: &list<byte>) list<byte>` — Computes the 64-byte RFC 2104 HMAC-SHA512 MAC of message under key.
- `func hex_sha512(key: &list<byte>, message: &list<byte>) str` — Computes HMAC-SHA512 as a 128-character lowercase hexadecimal string.
- `func hkdf_extract_sha256(salt: &list<byte>, ikm: &list<byte>) list<byte>` — RFC 5869 HKDF-Extract using SHA-256: PRK = HMAC-SHA256(salt, ikm).
- `func hkdf_expand_sha256(prk: &list<byte>, info: &list<byte>, length: int) (list<byte>, err)` — RFC 5869 HKDF-Expand using SHA-256, producing length bytes of output keying material.

## Verified Laws
- `law hmac_pad_bytes_distinct` (L111)
- `law hkdf_len_bounds` (L118)
- `law hkdf_blocks_samples` (L126)
- `law hkdf_blocks_nonpos_zero` (L135)
