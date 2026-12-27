# `std/window`

Pure-Pleb windowing and RGBA framebuffer presentation: Linux X11 core wire protocol + deterministic headless mode.

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `choice Event` (L13): Input and lifecycle events returned by poll_events().
- `struct Window` (L23): An open native X11 or headless software-framebuffer window.

## Functions
- `func x11_pad4(n: int) int` — Pure helper: pads an X11 request byte length up to a 4-byte word boundary.
- `func x11_req_words(byte_len: int) int` — Pure helper: converts padded byte length into X11 32-bit request word units.
- `func valid_window_dims(w: int, h: int) bool` — Pure helper: validates window dimensions (1..8192).
- `func x11_event_code(raw_type: int) int` — Pure helper: strips X11 event send_event bit (bit 7) to yield event code 0..127.
- `func push_all(dst: &mut list<byte>, src: list<byte>)`
- `func parse_display_num(display: str) (int, err)`
- `func read_xauth(display_num: int) (list<byte>, list<byte>)` — Reads MIT-MAGIC-COOKIE-1 credentials from XAUTHORITY / $HOME/.Xauthority when present.
- `func close_unix_err(u: &mut net::UnixConn, problem: err) err`
- `func open(title: str, width: int, height: int, headless: bool) (Window, err)` — Opens a window of dimensions (width, height). When headless is true, uses an in-memory RGBA framebuffer.
- `func present(win: &mut Window, frame: &image::Rgba) err` — Presents an RGBA framebuffer to the window (X11 PutImage ZPixmap in strips, or headless snapshot).
- `func poll_events(win: &mut Window) (list<Event>, err)` — Non-blocking poll of pending window/input events (returns empty list in headless mode).
- `func close(win: &mut Window) err` — Closes the window and disconnects from the X11 server when applicable.

## Verified Laws
- `law x11_pad4_samples` (L383)
- `law x11_pad4_nonpos_zero` (L391)
- `law window_dims_bounds` (L403)
- `law x11_event_code_strips_send_bit` (L412)
