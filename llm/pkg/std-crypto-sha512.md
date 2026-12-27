# `std/crypto/sha512`

FIPS 180-4 SHA-512 cryptographic hash function using exact unsigned (hi32, lo32) arithmetic.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func digest_size() int` — Digest size in bytes (64) and internal block size in bytes (128).
- `func block_size() int`
- `func padded_len(n: int) int` — Pure helper: computes padded SHA-512 message length (multiple of 128 bytes, >= n + 17).
- `func u64_add(a: (int, int), b: (int, int)) (int, int)`
- `func u64_xor(a: (int, int), b: (int, int)) (int, int)`
- `func u64_and(a: (int, int), b: (int, int)) (int, int)`
- `func u64_not(a: (int, int)) (int, int)`
- `func u64_rotr(a: (int, int), n: int) (int, int)`
- `func u64_shr(a: (int, int), n: int) (int, int)`
- `func sha512_k() list<(int, int)>`
- `func sum(data: &list<byte>) list<byte>` — Computes the 64-byte FIPS 180-4 SHA-512 digest of data.
- `func sum_str(text: str) list<byte>` — Computes the 64-byte SHA-512 digest of a UTF-8 string.
- `func sum_hex(data: &list<byte>) str` — Computes the 128-character lowercase hexadecimal SHA-512 digest of data.
- `func hex_str(text: str) str` — Computes the 128-character lowercase hexadecimal SHA-512 digest of a UTF-8 string.

## Verified Laws
- `law sha512_sizes` (L203)
- `law sha512_padded_len_samples` (L210)
- `law sha512_padded_len_negative_returns_block` (L218)
- `law sha512_padded_len_aligned_case` (L230)
