# `std/compress/zlib`

RFC 1950 (zlib) and RFC 1951 (DEFLATE) compression and decompression.
Pure Pleb implementation backed by std/math/bits hardware primitives and
Lean-replayed algebraic/bounds laws on live verification helpers.

Verified laws (Lean 4.34.0 replayed): **19**

## Functions
- `func adler_mod(x: int) int`
- `func adler_step_s1(s1: int, b: int) int`
- `func adler_step_s2(s2: int, next_s1: int) int`
- `func adler_combine(s1: int, s2: int) int`
- `func zlib_header_ok(cmf: int, flg: int) bool`
- `func stored_nlen_ok(len_val: int, nlen_val: int) bool`
- `func lz77_backref_ok(out_len: int, dist: int) bool`
- `func lz77_src_index(out_len: int, dist: int) int`
- `func kraft_next(left: int, count: int) int`
- `func adler32(data: list<byte>) int`
- `func reverse_bits(code: int, nbits: int) int`
- `func build_huffman( lengths:  &list<int>, num_syms: int ) (list<int>, list<int>, list<int>, list<int>, list<int>, bool)` — Build (prim[512], first_code[16], bl_count[16], first_sym[16], syms, ok)
- `func fixed_lit_lengths() list<int>`
- `func fixed_dist_lengths() list<int>`
- `func length_bases() list<int>`
- `func length_extras() list<int>`
- `func dist_bases() list<int>`
- `func dist_extras() list<int>`
- `func cl_order() list<int>`
- `func decode_sym( src:        &list<byte>, src_len:    int, st:         &mut list<int>, prim:       &list<int>, first_code: &list<int>, bl_count:   &list<int>, first_sym:  &list<int>, syms:       &list<int> ) (int, err)`
- `func read_bits(src: &list<byte>, src_len: int, st: &mut list<int>, nbits: int) (int, err)`
- `func decompress(src: list<byte>) (list<byte>, err)`
- `func put_bits(out: &mut list<byte>, bw: &mut list<int>, value: int, nbits: int)`
- `func flush_bits(out: &mut list<byte>, bw: &mut list<int>)`
- `func put_fixed_lit(out: &mut list<byte>, bw: &mut list<int>, sym: int)`
- `func emit_len_dist( out:      &mut list<byte>, bw:       &mut list<int>, l_bases:  &list<int>, l_extras: &list<int>, d_bases:  &list<int>, d_extras: &list<int>, mlen:     int, dist:     int )`
- `func compress(src: list<byte>) list<byte>`
- `func compress_level(src: list<byte>, level: int) (list<byte>, err)`

## Verified Laws
- `law adler_empty_identity` (L732)
- `law adler_combine_high_word` (L739)
- `law adler_step_zero_byte` (L746)
- `law adler_step_small_sum_exact` (L763)
- `law adler_step_small_bounds` (L780)
- `law zlib_header_presets_valid` (L797)
- `law zlib_header_rejects_bad_cm` (L804)
- `law zlib_header_rejects_fdict` (L811)
- `law stored_nlen_complement` (L818)
- `law stored_nlen_rejects_negative` (L835)
- `law stored_nlen_rejects_oversize` (L847)
- `law stored_nlen_bounds_endpoints` (L859)
- `law lz77_backref_rejects_zero` (L867)
- `law lz77_backref_rejects_past_start` (L874)
- `law lz77_backref_rejects_over_window` (L886)
- `law lz77_src_index_self_distance` (L898)
- `law kraft_zero_counts_doubles` (L905)
- `law kraft_exact_saturation_zero` (L912)
- `law kraft_fixed_huffman_complete` (L919)
