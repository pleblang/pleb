# `std/image/png`

RFC 2083 PNG encoder and decoder (8-bit RGBA & RGB, all 5 PNG scanline filters, CRC-32 verified).

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func paeth_predictor(a: int, b: int, c: int) int` — Pure helper: RFC 2083 Section 6.6 Paeth predictor for PNG scanline filtering.
- `func bytes_per_pixel(color_type: int) int` — Pure helper: bytes per pixel for supported PNG color types (2 = RGB, 6 = RGBA).
- `func scanline_bytes(width: int, bpp: int) int` — Pure helper: encoded raw scanline byte size (1 filter byte + width * bpp).
- `func push_all(dst: &mut list<byte>, src: list<byte>)`
- `func write_chunk(out: &mut list<byte>, chunk_type: str, data: &list<byte>)`
- `func encode(img: &image::Rgba) (list<byte>, err)` — Encodes an image::Rgba buffer into a standard 8-bit RGBA PNG byte stream.
- `func decode(data: &list<byte>) (image::Rgba, err)` — Decodes a standard 8-bit PNG (grayscale, RGB, gray+alpha, or RGBA) into an image::Rgba buffer.

## Verified Laws
- `law paeth_all_equal` (L215)
- `law paeth_samples` (L222)
- `law png_bpp_values` (L230)
- `law scanline_bytes_rgba` (L238)
