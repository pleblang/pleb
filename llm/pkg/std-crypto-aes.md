# `std/crypto/aes`

FIPS 197 AES-128 / AES-256 block cipher and NIST SP 800-38D AES-GCM AEAD.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func aes_rounds(key_len: int) int` — Pure helper: returns AES round count (10 for 16-byte key, 14 for 32-byte key, 0 if invalid).
- `func valid_gcm_nonce(nonce_len: int) bool` — Pure helper: validates standard 96-bit (12-byte) AES-GCM nonce length.
- `func gcm_sealed_len(plain_len: int) int` — Pure helper: AES-GCM ciphertext length = plaintext_len + 16-byte auth tag.
- `func sbox_table() list<int>`
- `func xtime(a: int) int`
- `func expand_key(key: &list<byte>, sbox: &list<int>) (list<int>, int, err)`
- `func encrypt_block_raw(sbox: &list<int>, rk: &list<int>, nr: int, inp: &list<int>) list<int>`
- `func encrypt_block(key: &list<byte>, block: &list<byte>) (list<byte>, err)` — Encrypts a single 16-byte block with AES-128 (16-byte key) or AES-256 (32-byte key).
- `func gf128_mul(x: list<int>, y: &list<int>) list<int>` — GF(2^128) multiplication X * Y in NIST SP 800-38D representation (polynomial R = 0xE1 << 120).
- `func block_to_words(b: &list<int>) list<int>`
- `func ghash_update(state: list<int>, h_words: &list<int>, data: &list<byte>) list<int>`
- `func gcm_ctr_xor( sbox:  &list<int>, rk:    &list<int>, nr:    int, nonce: &list<byte>, data:  &list<byte> ) list<byte>`
- `func gcm_tag( sbox:  &list<int>, rk:    &list<int>, nr:    int, nonce: &list<byte>, aad:   &list<byte>, ct:    &list<byte> ) list<byte>`
- `func gcm_seal( key:       &list<byte>, nonce:     &list<byte>, plaintext: &list<byte>, aad:       &list<byte> ) (list<byte>, err)` — Encrypts and authenticates plaintext using AES-GCM (16 or 32-byte key, 12-byte nonce).
- `func gcm_open( key:        &list<byte>, nonce:      &list<byte>, ciphertext: &list<byte>, aad:        &list<byte> ) (list<byte>, err)` — Verifies the 16-byte authentication tag and decrypts AES-GCM ciphertext || tag.

## Verified Laws
- `law aes_key_rounds` (L360)
- `law aes_gcm_nonce_12_only` (L367)
- `law aes_gcm_tag_overhead` (L374)
- `law aes_invalid_key_zero_rounds` (L381)
