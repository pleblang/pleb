# `std/math/bits`

Bitwise operations, fixed-width masking, rotations, and bit counting.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func byte_to_int(b: byte) int` — Converts a byte to an integer in 0..255.
- `func low_byte(v: int) byte` — Extracts the low 8 bits of v as a byte.
- `func bit_and(a: int, b: int) int` — Bitwise AND of two integers (64-bit machine word).
- `func bit_or(a: int, b: int) int` — Bitwise OR of two integers (64-bit machine word).
- `func bit_xor(a: int, b: int) int` — Bitwise XOR of two integers (64-bit machine word).
- `func shl(a: int, shift: int) int` — Logical left shift of a by shift bits.
- `func shr(a: int, shift: int) int` — Logical right shift of a by shift bits.
- `func mask8(v: int) int` — Masks v to an unsigned 8-bit integer (0..255).
- `func mask16(v: int) int` — Masks v to an unsigned 16-bit integer (0..65535).
- `func mask32(v: int) int` — Masks v to an unsigned 32-bit integer (0..4294967295).
- `func not32(v: int) int` — Bitwise NOT of an unsigned 32-bit value.
- `func rot32_norm(k: int) int` — Pure helper: reduces a 32-bit rotation count into 0..31.
- `func rot64_norm(k: int) int` — Pure helper: reduces a 64-bit rotation count into 0..63.
- `func wrap8(v: int) int` — Pure helper: wraps an integer into unsigned 8-bit arithmetic mod 256.
- `func wrap16(v: int) int` — Pure helper: wraps an integer into unsigned 16-bit arithmetic mod 65536.
- `func wrap32(v: int) int` — Pure helper: wraps an integer into unsigned 32-bit arithmetic mod 2^32.
- `func pack_u16_be(b0: int, b1: int) int` — Pure helper: 2-byte big-endian pack/unpack.
- `func u16_hi(v: int) int`
- `func u16_lo(v: int) int`
- `func swap16_val(v: int) int` — Pure helper: 1-byte swap identity for 16-bit values.
- `func rotl32(x: int, k: int) int` — Rotates unsigned 32-bit value x left by k bits.
- `func rotr32(x: int, k: int) int` — Rotates unsigned 32-bit value x right by k bits.
- `func rotl64(x: int, k: int) int` — Rotates 64-bit word x left by k bits (raw 64-bit bit pattern).
- `func rotr64(x: int, k: int) int` — Rotates 64-bit word x right by k bits (raw 64-bit bit pattern).
- `func ones_count32(x: int) int` — Returns the number of 1 bits in the low 32 bits of x.
- `func leading_zeros32(x: int) int` — Returns the number of leading zero bits in the low 32 bits of x (0..32).
- `func trailing_zeros32(x: int) int` — Returns the number of trailing zero bits in the low 32 bits of x (0..32).
- `func len32(x: int) int` — Returns the minimum number of bits needed to represent non-negative 32-bit x.
- `func reverse_bytes32(x: int) int` — Reverses the byte order of an unsigned 32-bit value.
- `func reverse_bytes64(x: int) int` — Reverses the byte order of a 64-bit word.

## Verified Laws
- `law rot32_norm_bounds` (L173)
- `law rot32_norm_nonneg_case` (L181)
- `law rot64_norm_cases` (L193)
- `law wrap8_cases` (L205)
- `law wrap8_boundary_samples` (L217)
- `law wrap16_cases` (L224)
- `law wrap32_cases` (L236)
- `law pack_u16_be_samples` (L251)
- `law swap16_samples` (L260)
- `law rot32_norm_zero_and_period` (L267)
