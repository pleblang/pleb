# `std/encoding/binary`

Fixed-width little-endian, big-endian, and LEB128 varint binary codecs.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func pack_u16_be(b0: int, b1: int) int` — Pure helper: pack/unpack big-endian 16-bit unsigned integer.
- `func pack_u16_le(b0: int, b1: int) int`
- `func zigzag_encode(n: int) int` — Pure helper: zigzag encode/decode for signed varints.
- `func zigzag_decode(u: int) int`
- `func uvarint_len_bound(v: int) int` — Pure helper: byte width required for a non-negative 32-bit unsigned varint.
- `func put_u16_le(v: int) list<byte>` — Encodes an unsigned 16-bit integer in little-endian byte order.
- `func put_u16_be(v: int) list<byte>` — Encodes an unsigned 16-bit integer in big-endian byte order.
- `func put_u32_le(v: int) list<byte>` — Encodes an unsigned 32-bit integer in little-endian byte order.
- `func put_u32_be(v: int) list<byte>` — Encodes an unsigned 32-bit integer in big-endian byte order.
- `func put_u64_le(v: int) list<byte>` — Encodes an unsigned 64-bit integer (0..2^64-1) in little-endian byte order.
- `func put_u64_be(v: int) list<byte>` — Encodes an unsigned 64-bit integer (0..2^64-1) in big-endian byte order.
- `func u16_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 16-bit little-endian integer at offset pos.
- `func u16_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 16-bit big-endian integer at offset pos.
- `func u32_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 32-bit little-endian integer at offset pos.
- `func u32_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 32-bit big-endian integer at offset pos.
- `func u64_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 64-bit little-endian integer at offset pos.
- `func u64_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 64-bit big-endian integer at offset pos.
- `func put_uvarint(v: int) (list<byte>, err)` — Encodes a non-negative integer as unsigned LEB128 varint.
- `func uvarint(data: &list<byte>, pos: int) (int, int, err)` — Decodes an unsigned LEB128 varint starting at pos, returning (value, bytes_read, err).
- `func put_varint(v: int) (list<byte>, err)` — Encodes a signed integer using zigzag + LEB128 varint.
- `func varint(data: &list<byte>, pos: int) (int, int, err)` — Decodes a zigzag LEB128 signed varint starting at pos.

## Verified Laws
- `law pack_u16_swap_symmetry` (L179)
- `law zigzag_roundtrip_samples` (L186)
- `law zigzag_zero_is_zero` (L199)
- `law zigzag_neg_one_is_one` (L206)
- `law uvarint_len_bound_range` (L213)
- `law uvarint_len_boundaries` (L245)
