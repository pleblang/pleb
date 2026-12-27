# `std/image`

RGBA software pixel buffer, clipping, primitives, and alpha-blended sprite blitting.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Color` (L6): 8-bit per channel RGBA color.
- `struct Rect` (L14): Integer axis-aligned rectangle.
- `struct Rgba` (L22): Contiguous row-major RGBA pixel buffer (4 bytes per pixel: R, G, B, A).

## Functions
- `func stride_bytes(width: int) int` — Pure helper: row stride in bytes for an RGBA image of width w.
- `func buffer_bytes(width: int, height: int) int` — Pure helper: total buffer byte count for an RGBA image of dimensions (w, h).
- `func pixel_offset(width: int, x: int, y: int) int` — Pure helper: byte offset of pixel (x, y) in row-major RGBA storage.
- `func in_bounds(width: int, height: int, x: int, y: int) bool` — Pure helper: returns true when (x, y) lies strictly inside [0, w) x [0, h).
- `func clamp_coord(v: int, limit: int) int` — Pure helper: clamps coordinate v into [0, limit].
- `func blend_channel(dst: int, src: int, alpha: int) int` — Pure helper: integer alpha blend of src over dst with alpha in 0..255.
- `func rgba(r: int, g: int, b: int, a: int) Color` — Constructs a Color from integer channels (masked to 0..255).
- `func new_rgba(width: int, height: int) (Rgba, err)` — Allocates a new RGBA pixel buffer filled with transparent black (0, 0, 0, 0).
- `func clear(img: &mut Rgba, c: Color)` — Fills the entire RGBA image with color c.
- `func set_pixel(img: &mut Rgba, x: int, y: int, c: Color)` — Sets pixel (x, y) to color c (clipped silently if out of bounds).
- `func blend_pixel(img: &mut Rgba, x: int, y: int, c: Color)` — Alpha-blends color c over pixel (x, y).
- `func get_pixel(img: &Rgba, x: int, y: int) Color` — Reads pixel (x, y), returning transparent black when out of bounds.
- `func fill_rect(img: &mut Rgba, x: int, y: int, w: int, h: int, c: Color)` — Fills an axis-aligned rectangle clipped to the image bounds.
- `func fill_circle(img: &mut Rgba, cx: int, cy: int, radius: int, c: Color)` — Draws a filled circle centered at (cx, cy) with integer radius r.
- `func draw_line(img: &mut Rgba, x0: int, y0: int, x1: int, y1: int, c: Color)` — Draws a 1-pixel line segment from (x0, y0) to (x1, y1) using Bresenham's algorithm.
- `func blit(dst: &mut Rgba, src: &Rgba, dx: int, dy: int)` — Alpha-blits sprite src onto dst with top-left corner at (dx, dy).

## Verified Laws
- `law stride_nonpos_zero` (L223)
- `law buffer_bytes_samples` (L235)
- `law pixel_offset_origin_zero` (L243)
- `law in_bounds_rejects_negative` (L250)
- `law clamp_coord_idempotent` (L262)
- `law blend_channel_endpoints` (L284)
