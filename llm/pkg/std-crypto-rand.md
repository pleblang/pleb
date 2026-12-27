# `std/crypto/rand`

Cryptographically secure random number generation backed by OS entropy (getrandom / BCrypt / arc4random).

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_byte_count(n: int) bool` — Pure helper: validates requested random byte count (0..1 MiB).
- `func rejection_limit32(bound: int) int` — Pure helper: computes unbiased rejection threshold for uniform [0, bound) sampling from 32-bit words.
- `func bytes(count: int) (list<byte>, err)` — Returns count cryptographically secure random bytes from the OS CSPRNG.
- `func u32() (int, err)` — Returns a cryptographically secure random unsigned 32-bit integer.
- `func u64() (int, err)` — Returns a cryptographically secure random unsigned 64-bit integer.
- `func token_hex(n_bytes: int) (str, err)` — Returns n random bytes formatted as a 2*n character lowercase hexadecimal token.
- `func intn(bound: int) (int, err)` — Returns a uniform CSPRNG integer in [0, bound) using rejection sampling (bound in 1..2^32).

## Verified Laws
- `law valid_byte_count_bounds` (L76)
- `law valid_byte_count_rejects_negative` (L84)
- `law rejection_limit_nonpos_zero` (L96)
- `law rejection_limit_power_of_two_exact` (L108)
