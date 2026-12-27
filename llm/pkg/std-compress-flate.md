# `std/compress/flate`

RFC 1951 raw DEFLATE compression and decompression (stored, fixed, and dynamic Huffman).

Verified laws (Lean 4.34.0 replayed): **5**

## Functions
- `func valid_btype(btype: int) bool` — Pure helper: validates RFC 1951 block type (0 = stored, 1 = fixed, 2 = dynamic; 3 = reserved).
- `func valid_level(level: int) bool` — Pure helper: validates DEFLATE compression level (0..9).
- `func stored_complement_ok(len: int, nlen: int) bool` — Pure helper: validates stored block LEN / NLEN one's-complement check.
- `func valid_match(dist: int, out_len: int) bool` — Pure helper: validates LZ77 sliding-window back-reference bounds.
- `func compress_level(src: list<byte>, level: int) (list<byte>, err)` — Compresses raw bytes into an RFC 1951 raw DEFLATE stream at the given level (0..9).
- `func compress(src: list<byte>) list<byte>` — Compresses raw bytes into an RFC 1951 raw DEFLATE stream at default level 6.
- `func decompress(src: list<byte>) (list<byte>, err)` — Decompresses an RFC 1951 raw DEFLATE stream into raw bytes.
- `func read_bits(src: &list<byte>, state: &mut list<int>, count: int) (int, bool)`
- `func align_byte(state: &mut list<int>)`
- `func read_aligned_byte(src: &list<byte>, state: &mut list<int>) (int, bool)`
- `func reverse_bits_n(code: int, nbits: int) int`
- `func build_huffman(lengths: &list<int>, max_bits: int) (list<int>, list<int>, err)`
- `func decode_sym( src:      &list<byte>, state:    &mut list<int>, syms:     &list<int>, lens:     &list<int>, max_bits: int ) (int, err)`
- `func inflate_raw(src: &list<byte>) (list<byte>, err)`

## Verified Laws
- `law flate_btype_valid_range` (L313)
- `law flate_level_valid_range` (L320)
- `law stored_complement_samples` (L327)
- `law valid_match_rejects_empty_window` (L335)
- `law valid_match_rejects_nonpos` (L347)
