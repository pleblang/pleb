# `std/compress/gzip`

RFC 1952 GZIP compression/decompression and IEEE 802.3 CRC-32 checksums.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func valid_gzip_header(id1: int, id2: int, cm: int, flg: int) bool` — Pure helper: validates RFC 1952 gzip header magic bytes (0x1f, 0x8b) and CM=8 (DEFLATE).
- `func isize_mod32(length: int) int` — Pure helper: checks whether gzip header flag bit `bit_mask` is set (for single-bit masks).
- `func min_gzip_len_ok(n: int) bool` — Pure helper: checks minimum gzip stream length (10-byte header + 8-byte trailer = 18 bytes).
- `func crc32_table() list<int>` — Builds the 256-entry IEEE 802.3 CRC-32 lookup table (polynomial 0xEDB88320).
- `func crc32(data: &list<byte>) int` — Computes the IEEE 802.3 CRC-32 checksum of data (standard gzip / PNG / ZIP CRC-32).
- `func compress_level(src: list<byte>, level: int) (list<byte>, err)` — Compresses src into an RFC 1952 GZIP stream at the given level (0..9).
- `func compress(src: list<byte>) list<byte>` — Compresses src into an RFC 1952 GZIP stream at default level 6.
- `func decompress(src: list<byte>) (list<byte>, err)` — Decompresses an RFC 1952 GZIP stream, verifying header, CRC-32, and ISIZE.

## Verified Laws
- `law gzip_magic_valid` (L125)
- `law gzip_rejects_bad_magic` (L133)
- `law gzip_rejects_reserved_flags` (L140)
- `law gzip_rejects_bad_method` (L152)
- `law min_gzip_len_boundary` (L164)
- `law isize_mod32_cases` (L171)
