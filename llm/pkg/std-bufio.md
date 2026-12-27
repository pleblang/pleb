# `std/bufio`

Buffered byte reader and writer over OS file descriptors or in-memory byte slices.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Reader` (L7): Buffered reader over an OS file descriptor (fd >= 0) or in-memory byte buffer (fd < 0).
- `struct Writer` (L16): Buffered writer over an OS file descriptor (fd >= 0) or in-memory byte sink (fd < 0).

## Functions
- `func clamp_cap(cap: int) int` — Pure helper: clamps buffer capacity into [64, 1048576].
- `func unread_count(pos: int, length: int) int` — Pure helper: bytes currently buffered unread between pos and len.
- `func free_space(buffered: int, cap: int) int` — Pure helper: remaining space available in a writer buffer before flush.
- `func new_reader(file: &os::File, cap: int) Reader` — Creates a buffered reader for an open OS file with buffer size cap (clamped to 64..1 MiB).
- `func new_reader_bytes(data: list<byte>) Reader` — Creates an in-memory buffered reader over an existing byte list.
- `func reader_buffered(r: &Reader) int` — Returns the number of unread bytes currently buffered in r.
- `func refill(r: &mut Reader) err`
- `func read_byte(r: &mut Reader) (opt<byte>, err)` — Reads a single byte, returning (opt.none, noerr) at EOF.
- `func read_until(r: &mut Reader, delim: byte) (list<byte>, bool, err)` — Reads bytes up to and including delim (or EOF if delim is not found).
- `func read_line(r: &mut Reader) (str, bool, err)` — Reads one UTF-8 line stripped of trailing '\n' and optional '\r'. Returns (line, has_line, err).
- `func read_exact(r: &mut Reader, n: int) (list<byte>, err)` — Reads exactly n bytes, returning an error if EOF is reached early.
- `func new_writer(file: &os::File, cap: int) Writer` — Creates a buffered writer for an open OS file with buffer size cap.
- `func new_writer_memory(cap: int) Writer` — Creates an in-memory buffered writer (flush is a no-op; read accumulated bytes via w.buf).
- `func writer_buffered(w: &Writer) int` — Returns bytes buffered waiting to be flushed.
- `func writer_available(w: &Writer) int` — Returns remaining buffer capacity before the next automatic flush.
- `func flush(w: &mut Writer) err` — Flushes buffered writer bytes to the underlying file descriptor.
- `func write(w: &mut Writer, data: &list<byte>) err` — Writes bytes into the buffered writer, flushing automatically when full.
- `func write_byte(w: &mut Writer, b: byte) err` — Writes a single byte into the buffered writer.
- `func write_str(w: &mut Writer, text: str) err` — Writes a UTF-8 string into the buffered writer.

## Verified Laws
- `law clamp_cap_bounds` (L199)
- `law clamp_cap_idempotent` (L216)
- `law unread_count_exact` (L233)
- `law unread_count_empty_at_end` (L255)
- `law free_space_exact` (L267)
- `law free_space_zero_when_full` (L286)
