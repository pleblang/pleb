# `std/archive/zip`

PKZIP archive reader and writer supporting Stored (0) and DEFLATE (8) compression.

Verified laws (Lean 4.34.0 replayed): **5**

## Types
- `struct Entry` (L9): A single file entry inside a ZIP archive.

## Functions
- `func valid_zip_method(method: int) bool` — Pure helper: validates ZIP compression method (0 = stored, 8 = DEFLATE).
- `func local_header_size(name_len: int, extra_len: int) int` — Pure helper: local file header size in bytes (30 fixed bytes + name + extra).
- `func central_header_size(name_len: int, extra_len: int, comment_len: int) int` — Pure helper: central directory record size in bytes (46 fixed bytes + name + extra + comment).
- `func push_all(dst: &mut list<byte>, src: list<byte>)`
- `func write(entries: &list<Entry>) (list<byte>, err)` — Writes entries into a standard PKZIP archive compatible with Python zipfile / Go archive/zip.
- `func read(data: &list<byte>) (list<Entry>, err)` — Reads a PKZIP archive, verifying Central Directory, Local Headers, and CRC-32 checksums.

## Verified Laws
- `law zip_methods_supported` (L180)
- `law local_header_min_size` (L187)
- `law central_header_min_size` (L194)
- `law central_exceeds_local_by_16` (L201)
- `law central_local_delta_samples` (L208)
