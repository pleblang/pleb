# `std/archive/tar`

POSIX USTAR tar archive reader and writer (512-byte blocks).

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct Entry` (L8): A single file or directory entry inside a POSIX USTAR tar archive.

## Functions
- `func pad512(size: int) int` — Pure helper: rounds byte size up to the next 512-byte tar block boundary.
- `func entry_block_bytes(size: int) int` — Pure helper: computes total tar bytes needed for a single entry (header + padded payload).
- `func is_octal_byte(b: int) bool` — Pure helper: validates octal digit ASCII byte ('0'..'7').
- `func put_str_field(hdr: &mut list<byte>, offset: int, max_len: int, text: str)`
- `func put_octal_field(hdr: &mut list<byte>, offset: int, width: int, value: int) err`
- `func read_cstr_field(data: &list<byte>, offset: int, width: int) (str, err)`
- `func read_octal_field(data: &list<byte>, offset: int, width: int) (int, err)`
- `func header_checksum(block: &list<byte>, offset: int) int`
- `func is_zero_block(data: &list<byte>, offset: int) bool`
- `func write(entries: &list<Entry>) (list<byte>, err)` — Creates a POSIX USTAR tar archive from entries.
- `func read(data: &list<byte>) (list<Entry>, err)` — Parses a POSIX USTAR tar archive into its list of entries, verifying header checksums.

## Verified Laws
- `law pad512_nonpos_zero` (L182)
- `law pad512_samples` (L194)
- `law entry_block_bytes_samples` (L202)
- `law octal_digit_boundaries` (L209)
