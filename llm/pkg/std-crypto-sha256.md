# `std/crypto/sha256`

FIPS 180-4 SHA-256 cryptographic hash function.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func digest_size() int` — Digest size in bytes (32) and internal block size in bytes (64).
- `func block_size() int`
- `func padded_len(n: int) int` — Pure helper: computes padded SHA-256 message length (multiple of 64 bytes, >= n + 9).
- `func sha256_k() list<int>`
- `func sum(data: &list<byte>) list<byte>` — Computes the 32-byte SHA-256 digest of data.
- `func sum_str(text: str) list<byte>` — Computes the 32-byte SHA-256 digest of a UTF-8 string.
- `func sum_hex(data: &list<byte>) str` — Computes the 64-character lowercase hexadecimal SHA-256 digest of data.
- `func hex_str(text: str) str` — Computes the 64-character lowercase hexadecimal SHA-256 digest of a UTF-8 string.

## Verified Laws
- `law sha256_sizes` (L134)
- `law sha256_padded_len_samples` (L141)
- `law sha256_padded_len_negative_returns_block` (L149)
- `law sha256_padded_len_aligned_case` (L161)
