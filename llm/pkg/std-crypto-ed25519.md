# `std/crypto/ed25519`

RFC 7748 X25519 Diffie-Hellman and RFC 8032 Ed25519 digital signatures over Curve25519.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_key_len(n: int) bool` — Pure helper: validates Ed25519 seed/public-key (32 bytes) and signature (64 bytes) lengths.
- `func valid_sig_len(n: int) bool`
- `func clamp_low_byte(b: int) int` — Pure helper: RFC 7748 / RFC 8032 low-byte scalar clamping (clears low 3 bits).
- `func clamp_high_byte(b: int) int` — Pure helper: RFC 7748 / RFC 8032 high-byte scalar clamping (clears bit 7, sets bit 6).
- `func field_p() int`
- `func group_l() int`
- `func curve_d() int`
- `func sqrt_m1() int`
- `func base_x() int`
- `func base_y() int`
- `func mod_norm(x: int, m: int) int`
- `func mod_pow(base: int, exp: int, m: int) int`
- `func mod_inv_p(x: int) int`
- `func le_to_int(bs: &list<byte>, start: int, count: int) int`
- `func int_to_le32(val: int) list<byte>`
- `func x25519(scalar: &list<byte>, u_point: &list<byte>) (list<byte>, err)` — Computes the RFC 7748 X25519 scalar multiplication X25519(scalar, u_point).
- `func x25519_public(private_key: &list<byte>) (list<byte>, err)` — Computes the RFC 7748 X25519 public key corresponding to a 32-byte private key.
- `func point_add(p1: (int, int, int, int), p2: (int, int, int, int)) (int, int, int, int)` — Extended homogeneous point (X, Y, Z, T) on twisted Edwards curve -x^2 + y^2 = 1 + d*x^2*y^2.
- `func point_mul(s: int, pt: (int, int, int, int)) (int, int, int, int)`
- `func base_point() (int, int, int, int)`
- `func point_encode(pt: (int, int, int, int)) list<byte>`
- `func point_decode(enc: &list<byte>) ((int, int, int, int), err)`
- `func expand_seed(seed: &list<byte>) (int, list<byte>)`
- `func public_key(seed: &list<byte>) (list<byte>, err)` — Derives the 32-byte RFC 8032 Ed25519 public key from a 32-byte private seed.
- `func sign(seed: &list<byte>, message: &list<byte>) (list<byte>, err)` — Signs message with a 32-byte Ed25519 private seed, producing a 64-byte RFC 8032 signature.
- `func verify(pub_key: &list<byte>, message: &list<byte>, signature: &list<byte>) (bool, err)` — Verifies a 64-byte RFC 8032 Ed25519 signature against a 32-byte public key and message.

## Verified Laws
- `law ed25519_key_and_sig_sizes` (L316)
- `law clamp_low_byte_samples` (L323)
- `law clamp_high_byte_samples` (L331)
- `law clamp_low_byte_clears_low_bits` (L339)
