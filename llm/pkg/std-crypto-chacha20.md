# `std/crypto/chacha20`

RFC 8439 ChaCha20 stream cipher, Poly1305 MAC, and ChaCha20-Poly1305 AEAD.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_key_nonce(key_len: int, nonce_len: int) bool` — Pure helper: validates RFC 8439 ChaCha20 key (32 bytes) and nonce (12 bytes) sizes.
- `func pad16_bytes(length: int) int` — Pure helper: Poly1305 16-byte block padding count (0..15).
- `func aead_sealed_len(plain_len: int) int` — Pure helper: AEAD sealed output size = plaintext + 16-byte Poly1305 tag.
- `func quarter_round(st: &mut list<int>, a: int, b: int, c: int, d: int)`
- `func chacha20_block(key: &list<byte>, counter: int, nonce: &list<byte>) list<byte>`
- `func xor_keystream( key:     &list<byte>, nonce:   &list<byte>, counter: int, data:    &list<byte> ) (list<byte>, err)` — Encrypts or decrypts data using RFC 8439 ChaCha20 with a 32-byte key, 12-byte nonce, and initial counter.
- `func le_bytes_to_int(data: &list<byte>, start: int, count: int) int`
- `func poly1305(one_time_key: &list<byte>, msg: &list<byte>) (list<byte>, err)` — Computes the 16-byte RFC 8439 Poly1305 authenticator using exact big-integer arithmetic mod (2^130 - 5).
- `func aead_mac_data(aad: &list<byte>, ct: &list<byte>) list<byte>`
- `func seal( key:       &list<byte>, nonce:     &list<byte>, plaintext: &list<byte>, aad:       &list<byte> ) (list<byte>, err)` — Encrypts and authenticates plaintext with RFC 8439 ChaCha20-Poly1305, returning ciphertext || 16-byte tag.
- `func open( key:        &list<byte>, nonce:      &list<byte>, ciphertext: &list<byte>, aad:        &list<byte> ) (list<byte>, err)` — Authenticates and decrypts RFC 8439 ChaCha20-Poly1305 ciphertext || 16-byte tag.

## Verified Laws
- `law chacha_key_nonce_valid` (L214)
- `law pad16_samples` (L221)
- `law pad16_nonpos_zero` (L229)
- `law chacha_aead_tag_overhead` (L241)
