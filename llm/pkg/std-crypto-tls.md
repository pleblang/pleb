# `std/crypto/tls`

RFC 8446 TLS 1.3 key schedule, encrypted record layer, and authenticated X25519+Ed25519 transport.

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct TlsConn` (L14): An established TLS 1.3 encrypted connection over TcpConn.

## Functions
- `func content_handshake() byte` — TLS 1.3 record content types (RFC 8446 Section 5.1).
- `func content_app_data() byte`
- `func content_alert() byte`
- `func valid_record_len(n: int) bool` — Pure helper: validates TLS 1.3 plaintext record length (<= 16384 bytes per RFC 8446).
- `func encrypted_record_len(plain_len: int) int` — Pure helper: encrypted TLS 1.3 record payload size = plaintext + 1 content-type byte + 16 AEAD tag.
- `func valid_record_version(ver: int) bool` — Pure helper: validates TLS 1.3 legacy record version 0x0303 (771).
- `func valid_content_type(ct: int) bool` — Pure helper: validates TLS 1.3 record content type (21=alert, 22=handshake, 23=application_data).
- `func hkdf_expand_label( secret:  &list<byte>, label:   str, context: &list<byte>, length:  int ) (list<byte>, err)` — RFC 8446 Section 7.1 HKDF-Expand-Label(Secret, Label, Context, Length).
- `func derive_secret(secret: &list<byte>, label: str, transcript: &list<byte>) (list<byte>, err)` — RFC 8446 Section 7.1 Derive-Secret(Secret, Label, Messages).
- `func record_nonce(iv: &list<byte>, seq: int) (list<byte>, err)` — RFC 8446 Section 5.3 per-record nonce: IV XOR padded 64-bit sequence number.
- `func encrypt_record( key:        &list<byte>, iv:         &list<byte>, seq:        int, inner_type: byte, plaintext:  &list<byte> ) (list<byte>, err)` — Encrypts a TLS 1.3 record using ChaCha20-Poly1305 (RFC 8446 Section 5.2).
- `func decrypt_record( key:    &list<byte>, iv:     &list<byte>, seq:    int, record: &list<byte> ) (byte, list<byte>, err)` — Decrypts and authenticates a TLS 1.3 encrypted record (5-byte header + ciphertext + tag).
- `func write_plain_record(conn: &net::TcpConn, ct: byte, body: &list<byte>) err`
- `func read_raw_record(conn: &net::TcpConn) (byte, list<byte>, list<byte>, err)`
- `func derive_traffic_keys( shared:     &list<byte>, transcript: &list<byte> ) (list<byte>, list<byte>, list<byte>, list<byte>, err)`
- `func client_handshake(conn: net::TcpConn, server_pub_key: &list<byte>) (TlsConn, err)` — Performs a TLS 1.3 X25519 + Ed25519 + ChaCha20-Poly1305 client handshake over an established TcpConn.
- `func server_handshake(conn: net::TcpConn, server_seed: &list<byte>) (TlsConn, err)` — Performs the server side of the TLS 1.3 X25519 + Ed25519 + ChaCha20-Poly1305 handshake.
- `func write_all(tc: &mut TlsConn, data: &list<byte>) err` — Encrypts and sends application data over a TlsConn (splitting into <= 16384-byte TLS records).
- `func read_record(tc: &mut TlsConn) (list<byte>, err)` — Receives and decrypts one application-data TLS record from a TlsConn.
- `func close(tc: &mut TlsConn) err` — Closes the underlying TCP socket of a TlsConn.

## Verified Laws
- `law tls_record_len_bounds` (L320)
- `law tls_encrypted_record_overhead` (L328)
- `law tls_record_version_0303` (L335)
- `law tls_content_types_valid` (L342)
