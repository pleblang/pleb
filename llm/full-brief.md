# Pleb Language Brief (LLM Reference)

Pleb is a statically-typed, self-hosted systems/app language with minimal syntax, borrow checking with CoW value semantics, total `err` channel (S4), acyclic call graph (no recursion, S3), canonical `pleb fmt` (S7), and Lean `4.34.0`-replayed `law`/`proof` blocks.

## Types & Literals
- Primitives: `int` (arbitrary precision, i64 fast path), `float` (f64), `bool`, `byte` (`0x00`..`0xff`), `str` (UTF-8), `err` (`noerr`, `error("fmt %s %d", a, b)`).
- String escapes: ONLY `"` and `\`. NEVER write `
`, ``, `	` in string literals (raises `E302`); use `str::newline()`, `str::cr()`, `str::tab()`, or byte literals `0x0a`/`0x0d`/`0x09`.
- Containers (no user generics): `list<T>`, `map<K, V>`, `opt<T>` (`opt.none`, `opt.some(v)`), `channel<T>`, `handle<T>`.
- Map literal requires explicit type: `m := map<str, int>{"a": 1}`. Empty typed container: `xs: list<int>`.
- User types: `type Alias = T`, `struct S { f: T, }`, `choice C { v1, v2(int), }`. No `&`/`&mut` inside structs (`E033`) or returns (`E034`).
- Match `choice` with expression-only `case x { v1 => expr1, v2(n) => expr2 }` (arms are expressions, NOT `{ stmt }` blocks).

## Ownership, Borrowing & S4 Errors
- Move by default; call `.clone()` to retain a value across a move (`E038`).
- Cannot borrow a temporary (`&[1]`, `&s.bytes()` raises `E035`): bind to a local variable first.
- Cannot simultaneously borrow `&mut xs` and `&xs` (`xs.push(xs[i].clone())` raises `E032`): bind `v := xs[i].clone()` then `xs.push(v)`.
- Option narrowing (`E001`): always access `.value` inside `if o.is_some { v := o.value ... }` (bind once, never combine with `&&`, never access after early `if !o.is_some { return }`).
- Total error channel (`E005`): every `err` variable MUST be compared directly against `noerr` (`e != noerr` / `e == noerr`) or returned from the same block. Never ignore an `err` or combine two `err` checks with `||` in a way that short-circuits checking the second.
- Division/modulo (`E014`): divisor must be a nonzero literal or a bare local variable guarded by `if d == 0 { ... }`.
- No recursion (`E106`): use `for` loops (`for i := 0; i < n; i = i + 1`, `for cond`, `for`, `for x in xs`).
- Anonymous functions `func(x: int) int { return x + 1 }` cannot capture outer variables.

## Laws & Proofs
- Only loop-free functions without `map` types can appear in `law` (`E209`/`E208`).
- Test-like form: `law name(x: int) { pred(x) }` (optional `proof { auto }` synthesizes explicit `case`/`cases`/`done` certificates replayed by Lean `4.34.0`).
- Explicit form: `case <bool_cond> { ... }`, `cases <var> { case <ctor> { ... } }`, `induct <var> { ... }` with `ih(...)`. Match exact guard shapes (`< 1` vs `>= 1`).
- `pleb test` reports `PROVED` laws and `PASS`/`FAIL` runtime `test_*` functions together.

## Minimal Working Example

```pleb
import std/io

func clamp_nonneg(x: int) int {
    if x < 0 { return 0 }
    return x
}

law clamp_nonneg_ge_zero(x: int) {
    clamp_nonneg(x) >= 0
}

func main() err {
    return io::print("ok " + clamp_nonneg(-5).to_str())
}
```

## CLI & Modules (`pleb.toml` v2)
- `pleb check [--lint|--certificates|--std]`, `pleb build [-O0|-O1|-O2]`, `pleb run`, `pleb test`, `pleb fmt`, `pleb doc [--format json --std]`.
- `pleb init <module>`, `pleb get <mod>@<ver>`, `pleb mod {tidy,verify,vendor,graph,why}`.

---

# Pleb Stdlib Index (56 modules; [N]=Lean laws)

std [1]: prelude
std/io: files/stdio
std/process: args/exec/exit
std/list [5]: list helpers
std/map: map helpers
std/sync [4]: chan/spawn/Mutex/WG/Sem/Once
std/hash: fast hashing
std/math/bits [10]: bitwise/rot/clz
std/unicode [11]: rune classes
std/utf8 [10]: UTF-8 codec
std/bytes [8]: byte buffers
std/str [8]: strings/Builder
std/json: JSON codec
std/sort [8]: sort/bsearch
std/slices [8]: slice utils
std/maps [4]: map utils
std/heap [8]: MinHeap/PQ
std/strconv [11]: int/float/bool parse
std/flag [6]: CLI flags
std/time [8]: Instant/RFC3339/sleep
std/fmt [6]: format/pad/hex
std/path [8]: POSIX paths/glob
std/os [6]: fd/stat/walk/env/pid
std/bufio [6]: buffered Reader/Writer
std/log [6]: structured logger
std/math [10]: IEEE754 trig/exp/sqrt
std/math/rand [6]: deterministic RNG
std/encoding/binary [6]: LE/BE/varint
std/encoding/hex [6]: hex codec
std/encoding/base64 [6]: base64/URL codec
std/encoding/csv [4]: RFC4180 CSV
std/encoding/toml [5]: TOML codec
std/encoding/json [4]: typed JSON helpers
std/compress/zlib [19]: RFC1950 zlib
std/compress/flate [5]: RFC1951 DEFLATE
std/compress/gzip [6]: RFC1952 gzip/CRC32
std/archive/tar [4]: USTAR/PAX tar
std/archive/zip [5]: PKZIP archive
std/crypto/rand [4]: CSPRNG
std/crypto/sha256 [4]: SHA-256
std/crypto/sha512 [4]: SHA-512
std/crypto/hmac [4]: HMAC/HKDF
std/crypto/aes [4]: AES-128/256-GCM
std/crypto/chacha20 [4]: ChaCha20-Poly1305
std/crypto/ed25519 [4]: Ed25519/X25519
std/net [13]: TCP/UDP/Unix/poll/epoll
std/net/url [6]: RFC3986 URL
std/crypto/tls [4]: TLS 1.3 handshake
std/net/http [6]: HTTP/1.1 client/server/SSE
std/regexp [6]: Thompson NFA regex
std/html [4]: HTML escape/strip
std/template [4]: auto-escaped templates
std/testing [4]: test assertions/bench
std/image [6]: RGBA canvas/draw
std/image/png [4]: PNG codec
std/window [4]: X11/headless framebuffer

---

# `std`

Verified laws (Lean 4.34.0 replayed): **1**

## Verified Laws
- `law no_prelude_arithmetic_state` (L2)

---

# `std/io`

## Functions
- `func print(text: str) err`
- `func eprint(text: str) err`
- `func input() (str, err)`
- `func read_file(path: str) (str, err)`
- `func read_bytes(path: str) (list<byte>, err)`
- `func write_file(path: str, content: str) err`
- `func create_bytes(path: str, content: list<byte>) err`
- `func create_executable(path: str, content: list<byte>) err`
- `func append_file(path: str, content: str) err`
- `func exists(path: str) bool`
- `func canonical_file(path: str) (opt<str>, err)`
- `func remove(path: str) err`
- `func rename(from: str, to: str) err`
- `func create_dir(path: str) err`
- `func remove_dir(path: str) err`
- `func list_dir(path: str) (list<str>, err)`
- `func kind(path: str, follow: bool) str`

---

# `std/process`

## Functions
- `func args() (list<str>, err)`
- `func paths(name: str) (list<str>, err)`
- `func current_dir() (str, err)`
- `func run(path: str, args: list<str>) (int, err)`
- `func output(path: str, args: list<str>) (int, str, str, err)`
- `func exit(status: int) err`

---

# `std/list`

Verified laws (Lean 4.34.0 replayed): **5**

## Functions
- `func empty_ints() list<int>`
- `func sum(values: list<int>) int`
- `func append(values: list<int>, value: int) list<int>`
- `func sort_ints(values: list<int>) list<int>`
- `func positive(value: int) bool`
- `func filter_positive(values: list<int>) list<int>`

## Verified Laws
- `law sum_is_zero_for_empty` (L10)
- `law sum_cons` (L17)
- `law len_push` (L24)
- `law filter_preserves_order` (L39)
- `law sort_is_idempotent` (L56)

---

# `std/map`

## Functions
- `func contains_key(entries: map<str, int>, key: str) bool` — Concrete key and value types are substituted by the compiler at each method call.

---

# `std/sync`

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct Semaphore` (L2): Channel-backed counting semaphore (permits > 0).
- `struct Mutex` (L8): Channel-backed mutual exclusion lock built from a 1-permit Semaphore.
- `struct WaitGroup` (L13): Channel-backed WaitGroup awaiting `count` worker completions.
- `struct Once` (L19): Channel-backed one-shot initialization gate.

## Functions
- `func send_int(channel_value: channel<int>, value: int) err` — Sends an integer value on a typed channel.
- `func valid_capacity(cap: int) bool` — Pure helper: validates semaphore / channel capacity (> 0).
- `func wg_next_count(cur: int, delta: int) int` — Pure helper: updates a WaitGroup pending count safely (clamped >= 0).
- `func sem_new(permits: int) (Semaphore, err)` — Creates a counting Semaphore initialized with `permits` available tokens.
- `func sem_acquire(sem: &Semaphore) err` — Acquires one permit from the Semaphore, blocking until available.
- `func sem_release(sem: &Semaphore) err` — Releases one permit back to the Semaphore.
- `func mutex_new() (Mutex, err)` — Creates an unlocked Mutex.
- `func mutex_lock(m: &Mutex) err` — Acquires the Mutex.
- `func mutex_unlock(m: &Mutex) err` — Releases the Mutex.
- `func wg_new(total: int) (WaitGroup, err)` — Creates a WaitGroup expecting `total` calls to wg_done().
- `func wg_done(wg: &WaitGroup) err` — Signals completion of one WaitGroup task.
- `func wg_wait(wg: &mut WaitGroup) err` — Blocks until all `count` tasks have signaled wg_done().
- `func once_new() (Once, err)` — Creates a Once gate with a single execution token.
- `func once_claim(o: &Once) bool` — Returns true for the single winning caller of once_claim(), false for all subsequent callers.

## Verified Laws
- `law valid_capacity_positive` (L124)
- `law valid_capacity_rejects_nonpos` (L131)
- `law wg_next_count_clamps_negative` (L143)
- `law wg_next_count_samples` (L158)

---

# `std/hash`

## Functions
- `func hash_str(value: str) int`
- `func hash_int(value: int) int`
- `func hash_bytes(value: list<byte>) int`

---

# `std/math/bits`

Bitwise operations, fixed-width masking, rotations, and bit counting.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func byte_to_int(b: byte) int` — Converts a byte to an integer in 0..255.
- `func low_byte(v: int) byte` — Extracts the low 8 bits of v as a byte.
- `func bit_and(a: int, b: int) int` — Bitwise AND of two integers (64-bit machine word).
- `func bit_or(a: int, b: int) int` — Bitwise OR of two integers (64-bit machine word).
- `func bit_xor(a: int, b: int) int` — Bitwise XOR of two integers (64-bit machine word).
- `func shl(a: int, shift: int) int` — Logical left shift of a by shift bits.
- `func shr(a: int, shift: int) int` — Logical right shift of a by shift bits.
- `func mask8(v: int) int` — Masks v to an unsigned 8-bit integer (0..255).
- `func mask16(v: int) int` — Masks v to an unsigned 16-bit integer (0..65535).
- `func mask32(v: int) int` — Masks v to an unsigned 32-bit integer (0..4294967295).
- `func not32(v: int) int` — Bitwise NOT of an unsigned 32-bit value.
- `func rot32_norm(k: int) int` — Pure helper: reduces a 32-bit rotation count into 0..31.
- `func rot64_norm(k: int) int` — Pure helper: reduces a 64-bit rotation count into 0..63.
- `func wrap8(v: int) int` — Pure helper: wraps an integer into unsigned 8-bit arithmetic mod 256.
- `func wrap16(v: int) int` — Pure helper: wraps an integer into unsigned 16-bit arithmetic mod 65536.
- `func wrap32(v: int) int` — Pure helper: wraps an integer into unsigned 32-bit arithmetic mod 2^32.
- `func pack_u16_be(b0: int, b1: int) int` — Pure helper: 2-byte big-endian pack/unpack.
- `func u16_hi(v: int) int`
- `func u16_lo(v: int) int`
- `func swap16_val(v: int) int` — Pure helper: 1-byte swap identity for 16-bit values.
- `func rotl32(x: int, k: int) int` — Rotates unsigned 32-bit value x left by k bits.
- `func rotr32(x: int, k: int) int` — Rotates unsigned 32-bit value x right by k bits.
- `func rotl64(x: int, k: int) int` — Rotates 64-bit word x left by k bits (raw 64-bit bit pattern).
- `func rotr64(x: int, k: int) int` — Rotates 64-bit word x right by k bits (raw 64-bit bit pattern).
- `func ones_count32(x: int) int` — Returns the number of 1 bits in the low 32 bits of x.
- `func leading_zeros32(x: int) int` — Returns the number of leading zero bits in the low 32 bits of x (0..32).
- `func trailing_zeros32(x: int) int` — Returns the number of trailing zero bits in the low 32 bits of x (0..32).
- `func len32(x: int) int` — Returns the minimum number of bits needed to represent non-negative 32-bit x.
- `func reverse_bytes32(x: int) int` — Reverses the byte order of an unsigned 32-bit value.
- `func reverse_bytes64(x: int) int` — Reverses the byte order of a 64-bit word.

## Verified Laws
- `law rot32_norm_bounds` (L173)
- `law rot32_norm_nonneg_case` (L181)
- `law rot64_norm_cases` (L193)
- `law wrap8_cases` (L205)
- `law wrap8_boundary_samples` (L217)
- `law wrap16_cases` (L224)
- `law wrap32_cases` (L236)
- `law pack_u16_be_samples` (L251)
- `law swap16_samples` (L260)
- `law rot32_norm_zero_and_period` (L267)

---

# `std/unicode`

Unicode scalar value classification and ASCII case conversion.

Verified laws (Lean 4.34.0 replayed): **11**

## Functions
- `func is_surrogate(r: int) bool` — Returns true when r is a UTF-16 surrogate code point (U+D800..U+DFFF).
- `func is_valid_rune(r: int) bool` — Returns true when r is a valid Unicode scalar value (0..0x10FFFF, excluding surrogates).
- `func is_ascii(r: int) bool` — Returns true when r is a 7-bit ASCII code point (0..127).
- `func is_digit(r: int) bool` — Returns true when r is an ASCII decimal digit ('0'..'9').
- `func is_hex_digit(r: int) bool` — Returns true when r is an ASCII hexadecimal digit ('0'..'9', 'A'..'F', 'a'..'f').
- `func is_upper(r: int) bool` — Returns true when r is an ASCII uppercase letter ('A'..'Z').
- `func is_lower(r: int) bool` — Returns true when r is an ASCII lowercase letter ('a'..'z').
- `func is_letter(r: int) bool` — Returns true when r is an ASCII letter ('A'..'Z' or 'a'..'z').
- `func is_alnum(r: int) bool` — Returns true when r is an ASCII alphanumeric character.
- `func is_space(r: int) bool` — Returns true when r is whitespace (ASCII space/tab/LF/VT/FF/CR, NBSP, or U+3000).
- `func is_control(r: int) bool` — Returns true when r is an ASCII control character (0..31 or 127).
- `func is_print(r: int) bool` — Returns true when r is a printable ASCII character (32..126).
- `func is_punct(r: int) bool` — Returns true when r is an ASCII punctuation character.
- `func to_lower(r: int) int` — Maps ASCII uppercase letters to lowercase; leaves all other runes unchanged.
- `func to_upper(r: int) int` — Maps ASCII lowercase letters to uppercase; leaves all other runes unchanged.
- `func sanitize_rune(r: int) int` — Maps a Unicode scalar value to a replacement character (U+FFFD) when invalid.

## Verified Laws
- `law surrogate_not_valid` (L93)
- `law ascii_boundaries_valid` (L110)
- `law negative_not_valid_rune` (L118)
- `law above_max_not_valid_rune` (L130)
- `law max_unicode_valid` (L142)
- `law digit_is_hex_digit` (L151)
- `law letter_implies_alnum` (L168)
- `law to_lower_on_upper` (L180)
- `law to_upper_on_lower` (L197)
- `law case_conversion_samples` (L214)
- `law sanitize_preserves_valid` (L223)

---

# `std/utf8`

UTF-8 encoding, decoding, and validation over byte slices and strings.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func rune_len(r: int) int` — Returns the number of UTF-8 bytes required to encode r, or 0 if r is not a valid Unicode scalar.
- `func is_cont_val(b: int) bool` — Pure helper: true when b is a UTF-8 continuation byte (0x80..0xBF).
- `func is_start_val(b: int) bool` — Pure helper: true when b starts a UTF-8 sequence (not a continuation byte).
- `func enc2_b0(r: int) int` — Pure helper: lead byte of a 2-byte UTF-8 sequence for code point r (0x80..0x7FF).
- `func enc2_b1(r: int) int` — Pure helper: continuation byte of a 2-byte UTF-8 sequence.
- `func dec2(b0: int, b1: int) int` — Pure helper: reconstruct a 2-byte UTF-8 code point from its two bytes.
- `func enc3_b0(r: int) int` — Pure helper: lead and continuation bytes of a 3-byte UTF-8 sequence.
- `func enc3_b1(r: int) int`
- `func enc3_b2(r: int) int`
- `func dec3(b0: int, b1: int, b2: int) int` — Pure helper: reconstruct a 3-byte UTF-8 code point from its three bytes.
- `func enc4_b0(r: int) int` — Pure helper: lead and continuation bytes of a 4-byte UTF-8 sequence.
- `func enc4_b1(r: int) int`
- `func enc4_b2(r: int) int`
- `func enc4_b3(r: int) int`
- `func dec4(b0: int, b1: int, b2: int, b3: int) int` — Pure helper: reconstruct a 4-byte UTF-8 code point from its four bytes.
- `func rune_start(b: byte) bool` — Returns true when b is the start byte of a UTF-8 code point.
- `func encode_rune(r: int) (list<byte>, err)` — Encodes a Unicode scalar value r into 1..4 UTF-8 bytes, or returns an error when invalid.
- `func decode_rune(data: &list<byte>, pos: int) (int, int, err)` — Decodes one UTF-8 rune starting at pos in data, returning (rune, byte_width, err).
- `func valid(data: &list<byte>) bool` — Returns true when data consists entirely of valid UTF-8 sequences.
- `func valid_str(s: str) bool` — Returns true when string s is valid UTF-8.
- `func rune_count(data: &list<byte>) (int, err)` — Counts the number of UTF-8 runes in data, or returns an error on invalid UTF-8.
- `func decode_all(data: &list<byte>) (list<int>, err)` — Decodes every rune in data into a list of code points.
- `func encode_all(runes: &list<int>) (list<byte>, err)` — Encodes a list of Unicode scalar values into a UTF-8 byte sequence.

## Verified Laws
- `law rune_len_bounds` (L181)
- `law rune_len_boundaries` (L238)
- `law above_max_rune_len_zero` (L250)
- `law surrogate_rune_len_zero` (L262)
- `law negative_rune_len_zero` (L289)
- `law utf8_2byte_roundtrip_samples` (L301)
- `law utf8_3byte_roundtrip_samples` (L310)
- `law utf8_4byte_roundtrip_samples` (L319)
- `law start_and_cont_disjoint` (L328)
- `law start_and_cont_samples` (L340)

---

# `std/bytes`

Byte-buffer builder and byte-slice utilities.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Buffer` (L8): Mutable byte buffer supporting amortized O(1) appends.

## Functions
- `func clamp_index(idx: int, length: int) int` — Pure helper: clamps an index into [0, length] when length >= 0.
- `func clamp_range(start: int, end: int, length: int) (int, int)` — Pure helper: computes clamped slice range (start, end) with 0 <= start <= end <= length.
- `func slice_len(start: int, end: int, length: int) int` — Pure helper: clamped slice length.
- `func repeat_total(unit_len: int, count: int) int` — Pure helper: repeat count clamped to >= 0.
- `func new() Buffer` — Creates an empty byte buffer.
- `func from_bytes(data: list<byte>) Buffer` — Creates a buffer initialized with bytes.
- `func from_str(text: str) Buffer` — Creates a buffer initialized with the UTF-8 bytes of text.
- `func len(buf: &Buffer) int` — Returns the number of bytes in the buffer.
- `func write_byte(buf: &mut Buffer, value: byte)` — Appends a single byte to the buffer.
- `func write_bytes(buf: &mut Buffer, chunk: &list<byte>)` — Appends all bytes from chunk to the buffer.
- `func write_str(buf: &mut Buffer, text: str)` — Appends the UTF-8 bytes of text to the buffer.
- `func reset(buf: &mut Buffer)` — Clears the buffer contents.
- `func into_bytes(buf: Buffer) list<byte>` — Consumes the buffer and returns its byte list.
- `func to_str(data: list<byte>) (str, err)` — Decodes a byte list into a UTF-8 string in O(n), returning an error on invalid UTF-8.
- `func equal(a: &list<byte>, b: &list<byte>) bool` — Returns true when a and b have the same length and identical bytes.
- `func compare(a: &list<byte>, b: &list<byte>) int` — Lexicographically compares a and b, returning -1, 0, or 1.
- `func has_prefix(data: &list<byte>, prefix: &list<byte>) bool` — Returns true when data begins with prefix.
- `func has_suffix(data: &list<byte>, suffix: &list<byte>) bool` — Returns true when data ends with suffix.
- `func index_of(haystack: &list<byte>, needle: &list<byte>) int` — Returns the first index of needle in haystack, or -1 if absent.
- `func contains(haystack: &list<byte>, needle: &list<byte>) bool` — Returns true when needle occurs anywhere inside haystack.
- `func slice(data: &list<byte>, start: int, end: int) list<byte>` — Returns the subslice data[start..end] clamped to valid bounds.
- `func concat(a: list<byte>, b: list<byte>) list<byte>` — Concatenates two byte lists.
- `func repeat(data: &list<byte>, count: int) list<byte>` — Repeats data count times (empty if count <= 0).
- `func join(sep: &list<byte>, parts: &list<list<byte>>) list<byte>` — Joins parts with sep between consecutive entries.
- `func split(data: &list<byte>, sep: &list<byte>) list<list<byte>>` — Splits data on every occurrence of sep.
- `func trim_space(data: &list<byte>) list<byte>` — Trims leading and trailing ASCII whitespace bytes.

## Verified Laws
- `law clamp_index_nonneg` (L261)
- `law clamp_index_le_length` (L283)
- `law clamp_index_idempotent` (L310)
- `law clamp_index_preserves_valid` (L333)
- `law slice_len_exact_in_bounds` (L362)
- `law slice_len_full` (L412)
- `law slice_len_empty_when_inverted` (L427)
- `law repeat_total_zero_on_nonpos` (L449)

---

# `std/str`

String utilities and O(n) string Builder.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Builder` (L7): Linear-time string builder accumulating string chunks without O(n^2) concatenation.

## Functions
- `func join(separator: str, parts: list<str>) str` — Joins parts with separator placed between adjacent elements.
- `func ascii_lower_byte(b: int) int` — Pure helper: ASCII uppercase to lowercase byte value.
- `func ascii_upper_byte(b: int) int` — Pure helper: ASCII lowercase to uppercase byte value.
- `func clamp_pos(pos: int, length: int) int` — Pure helper: clamps string slice position into [0, length].
- `func pad_needed(current_len: int, width: int) int` — Pure helper: padding needed to reach width from current_len.
- `func builder() Builder` — Creates an empty string Builder.
- `func write(b: &mut Builder, text: str)` — Appends text to the Builder.
- `func newline() str` — Returns a single-character ASCII newline string (LF, 0x0A).
- `func cr() str` — Returns a single-character ASCII carriage return string (CR, 0x0D).
- `func tab() str` — Returns a single-character ASCII horizontal tab string (TAB, 0x09).
- `func write_line(b: &mut Builder, text: str)` — Appends text followed by a newline to the Builder.
- `func finish(b: Builder) str` — Consumes the Builder and returns the concatenated string in O(n) time.
- `func from_bytes(data: list<byte>) (str, err)` — Decodes UTF-8 bytes into a string, returning an error on invalid UTF-8.
- `func contains(text: str, needle: str) bool` — Returns true when text contains needle.
- `func starts_with(text: str, prefix: str) bool` — Returns true when text begins with prefix.
- `func ends_with(text: str, suffix: str) bool` — Returns true when text ends with suffix.
- `func index_of(text: str, needle: str) int` — Returns the first byte index of needle in text, or -1 if absent.
- `func last_index_of(text: str, needle: str) int` — Returns the last byte index of needle in text, or -1 if absent.
- `func count(text: str, needle: str) int` — Counts non-overlapping occurrences of needle in text.
- `func replace(text: str, old: str, replacement: str, max_count: int) str` — Replaces up to max_count non-overlapping occurrences of old with replacement (negative = all).
- `func replace_all(text: str, old: str, replacement: str) str` — Replaces every non-overlapping occurrence of old with replacement.
- `func trim(text: str) str` — Trims leading and trailing whitespace.
- `func trim_left(text: str) str` — Trims leading ASCII whitespace.
- `func trim_right(text: str) str` — Trims trailing ASCII whitespace.
- `func trim_prefix(text: str, prefix: str) str` — Removes prefix when present.
- `func trim_suffix(text: str, suffix: str) str` — Removes suffix when present.
- `func split(text: str, sep: str) list<str>` — Splits text by delimiter.
- `func split_lines(text: str) list<str>` — Splits text into lines on '\n', stripping optional trailing '\r'.
- `func fields(text: str) list<str>` — Splits text around runs of ASCII whitespace, omitting empty segments.
- `func to_lower(text: str) str` — Converts ASCII uppercase letters to lowercase.
- `func to_upper(text: str) str` — Converts ASCII lowercase letters to uppercase.
- `func repeat(text: str, n: int) str` — Repeats text n times.
- `func pad_left(text: str, width: int, fill: str) str` — Left-pads text with fill up to width bytes.
- `func pad_right(text: str, width: int, fill: str) str` — Right-pads text with fill up to width bytes.
- `func equal_fold(a: str, b: str) bool` — Case-insensitive ASCII string equality.

## Verified Laws
- `law ascii_lower_byte_on_upper` (L308)
- `law ascii_upper_byte_on_lower` (L325)
- `law ascii_case_byte_samples` (L342)
- `law ascii_lower_preserves_below_65` (L352)
- `law clamp_pos_nonneg` (L364)
- `law clamp_pos_idempotent` (L386)
- `law pad_needed_zero_when_fit` (L408)
- `law pad_needed_exact_diff` (L420)

---

# `std/json`

## Types
- `struct JsonToken` (L5): 
- `struct JsonFrame` (L10): 
- `choice JsonWork` (L18): 
- `struct JsonPieces` (L23): 

## Functions
- `func push_value(frame: JsonFrame, value: json) (JsonFrame, err)` — Token kinds are scalar, [, ], {, }, :, and comma, numbered from zero.
- `func punctuation(frame: JsonFrame, kind: int) (JsonFrame, err)`
- `func finish(frame: JsonFrame, kind: int) (json, err)`
- `func parse(text: str) (json, err)`
- `func array_pieces(values: list<json>) (JsonPieces, err)`
- `func object_pieces(entries: map<str, json>) (JsonPieces, err)`
- `func scalar_pieces(value: json) (JsonPieces, err)`
- `func value_pieces(value: json) (JsonPieces, err)`
- `func expand(work: JsonWork) (JsonPieces, err)`
- `func stringify(value: json) (str, err)`

---

# `std/sort`

Iterative O(n log n) sorting and binary search over lists.

Verified laws (Lean 4.34.0 replayed): **8**

## Functions
- `func mid_point(lo: int, hi: int) int` — Pure helper: midpoint of [lo, hi) avoiding overflow.
- `func cmp_int(a: int, b: int) int` — Pure helper: 3-way integer comparison (-1, 0, 1).
- `func sorted_canonical(xs: list<int>) list<int>` — Pure helper: sorted-ints wrapper for algebraic laws.
- `func is_sorted_ints(xs: &list<int>) bool` — Returns true when xs is sorted in non-decreasing order.
- `func is_sorted_strs(xs: &list<str>) bool` — Returns true when xs is sorted in non-decreasing lexicographical order.
- `func ints(xs: list<int>) list<int>` — Sorts a list of integers in ascending order (stable, iterative).
- `func ints_by(xs: list<int>, less: func(int, int) bool) list<int>` — Sorts a list of integers using a custom `less(a, b)` comparator (bottom-up mergesort, O(n log n)).
- `func strs(xs: list<str>) list<str>` — Sorts a list of strings in ascending lexicographical order (bottom-up mergesort, O(n log n)).
- `func strs_by(xs: list<str>, less: func(str, str) bool) list<str>` — Sorts a list of strings using a custom comparator (bottom-up mergesort, O(n log n)).
- `func floats(xs: list<float>) list<float>` — Sorts a list of floats in ascending order (bottom-up mergesort, O(n log n)).
- `func search_ints(xs: &list<int>, target: int) int` — Lower-bound binary search on a sorted list of integers: smallest index i where xs[i] >= target.
- `func binary_search_ints(xs: &list<int>, target: int) (int, bool)` — Binary search on a sorted list of integers, returning (index, found).
- `func search_strs(xs: &list<str>, target: str) int` — Lower-bound binary search on a sorted list of strings.
- `func binary_search_strs(xs: &list<str>, target: str) (int, bool)` — Binary search on a sorted list of strings, returning (index, found).

## Verified Laws
- `law cmp_int_reflexive` (L249)
- `law cmp_int_antisymmetric` (L256)
- `law cmp_int_bounds` (L273)
- `law cmp_int_zero_iff_equal` (L290)
- `law mid_point_equal` (L307)
- `law mid_point_samples` (L314)
- `law mid_point_even_samples` (L322)
- `law sorted_canonical_idempotent` (L329)

---

# `std/slices`

Common list and slice helpers for ints, strings, and bytes.

Verified laws (Lean 4.34.0 replayed): **8**

## Functions
- `func concat_ints(a: list<int>, b: list<int>) list<int>` — Pure helper: concatenates two integer lists.
- `func prepend_int(x: int, xs: list<int>) list<int>` — Pure helper: prepends an element to an integer list.
- `func append_int(xs: list<int>, x: int) list<int>` — Pure helper: appends an element to an integer list.
- `func sum_ints(xs: list<int>) int` — Pure helper: sum of all integers in xs.
- `func is_nonneg(x: int) bool` — Pure helper: checks whether x is non-negative.
- `func keep_nonneg(xs: list<int>) list<int>` — Pure helper: filters non-negative integers preserving order.
- `func index_int(xs: &list<int>, target: int) int` — Returns the first index of target in xs, or -1 if absent.
- `func contains_int(xs: &list<int>, target: int) bool` — Returns true when target appears in xs.
- `func index_str(xs: &list<str>, target: str) int` — Returns the first index of target in xs, or -1 if absent.
- `func contains_str(xs: &list<str>, target: str) bool` — Returns true when target appears in xs.
- `func equal_ints(a: &list<int>, b: &list<int>) bool` — Returns true when a and b contain identical integers.
- `func equal_strs(a: &list<str>, b: &list<str>) bool` — Returns true when a and b contain identical strings.
- `func equal_bytes(a: &list<byte>, b: &list<byte>) bool` — Returns true when a and b contain identical bytes.
- `func reverse_ints(xs: list<int>) list<int>` — Returns a new list with elements of xs in reverse order.
- `func reverse_strs(xs: list<str>) list<str>` — Returns a new list with string elements in reverse order.
- `func min_int(xs: &list<int>) opt<int>` — Returns the minimum integer in xs, or opt.none if xs is empty.
- `func max_int(xs: &list<int>) opt<int>` — Returns the maximum integer in xs, or opt.none if xs is empty.
- `func unique_sorted_ints(xs: &list<int>) list<int>` — Removes consecutive duplicate integers from a sorted list.
- `func unique_sorted_strs(xs: &list<str>) list<str>` — Removes consecutive duplicate strings from a sorted list.
- `func concat_strs(a: list<str>, b: list<str>) list<str>` — Concatenates two string lists.

## Verified Laws
- `law concat_ints_len` (L147)
- `law concat_ints_nil_right` (L162)
- `law concat_ints_assoc` (L177)
- `law prepend_int_len` (L193)
- `law append_int_len` (L200)
- `law sum_ints_concat` (L215)
- `law sum_ints_prepend` (L230)
- `law keep_nonneg_distributes` (L237)

---

# `std/maps`

Helper operations for string-keyed maps with deterministic sorted iteration.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func insert_size_bound(n: int, existed: bool) int` — Pure helper: count bound after inserting a key into a map of size n.
- `func delete_size_bound(n: int, existed: bool) int` — Pure helper: count bound after deleting a key from a map of size n.
- `func keys_sorted_si(m: &map<str, int>) list<str>` — Returns the keys of a map<str, int> sorted lexicographically.
- `func keys_sorted_ss(m: &map<str, str>) list<str>` — Returns the keys of a map<str, str> sorted lexicographically.
- `func values_si(m: &map<str, int>) list<int>` — Returns the values of a map<str, int> ordered by sorted key.
- `func values_ss(m: &map<str, str>) list<str>` — Returns the values of a map<str, str> ordered by sorted key.
- `func contains_si(m: &map<str, int>, key: str) bool` — Returns true when key exists in map<str, int>.
- `func contains_ss(m: &map<str, str>, key: str) bool` — Returns true when key exists in map<str, str>.
- `func get_or_si(m: &map<str, int>, key: str, fallback: int) int` — Looks up key in map<str, int>, returning fallback when absent.
- `func get_or_ss(m: &map<str, str>, key: str, fallback: str) str` — Looks up key in map<str, str>, returning fallback when absent.
- `func merge_si(base: map<str, int>, overrides: &map<str, int>) map<str, int>` — Returns a merged map<str, int> where entries in overrides take precedence over base.
- `func merge_ss(base: map<str, str>, overrides: &map<str, str>) map<str, str>` — Returns a merged map<str, str> where entries in overrides take precedence over base.
- `func equal_si(a: &map<str, int>, b: &map<str, int>) bool` — Returns true when two map<str, int> values have identical keys and values.
- `func equal_ss(a: &map<str, str>, b: &map<str, str>) bool` — Returns true when two map<str, str> values have identical keys and values.

## Verified Laws
- `law insert_size_cases` (L136)
- `law insert_then_delete_samples` (L143)
- `law delete_size_cases` (L153)
- `law delete_absent_preserves_size` (L168)

---

# `std/heap`

Binary min-heap and keyed priority queue.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct MinHeap` (L4): Binary min-heap of integers.
- `struct PriorityQueue` (L9): Min-priority queue mapping integer priorities to string payloads.

## Functions
- `func parent_idx(i: int) int` — Pure helper: parent index of node i in a 0-indexed binary heap.
- `func left_child(i: int) int` — Pure helper: left child index of node i in a 0-indexed binary heap.
- `func right_child(i: int) int` — Pure helper: right child index of node i in a 0-indexed binary heap.
- `func new_min() MinHeap` — Creates an empty integer min-heap.
- `func len(h: &MinHeap) int` — Returns the number of elements in the heap.
- `func is_empty(h: &MinHeap) bool` — Returns true when the heap has no elements.
- `func peek(h: &MinHeap) opt<int>` — Returns the smallest element without removing it.
- `func push(h: &mut MinHeap, value: int)` — Inserts value into the min-heap in O(log n) time.
- `func pop(h: &mut MinHeap) opt<int>` — Removes and returns the smallest element in O(log n) time.
- `func pq_new() PriorityQueue` — Creates an empty keyed priority queue.
- `func pq_len(q: &PriorityQueue) int` — Returns the number of items in the priority queue.
- `func pq_push(q: &mut PriorityQueue, priority: int, value: str)` — Inserts (priority, value) into the priority queue.
- `func pq_pop(q: &mut PriorityQueue) opt<(int, str)>` — Removes and returns the lowest-priority (priority, value) entry.

## Verified Laws
- `law parent_of_root_is_zero` (L155)
- `law parent_of_negative_is_zero` (L162)
- `law parent_of_children_samples` (L174)
- `law left_child_lt_right_child` (L184)
- `law left_child_formula` (L191)
- `law right_child_formula` (L198)
- `law root_children_indices` (L205)
- `law child_step_samples` (L213)

---

# `std/strconv`

String conversions for integers, booleans, floats, and quoted strings.

Verified laws (Lean 4.34.0 replayed): **11**

## Functions
- `func valid_base(base: int) bool` — Pure helper: returns true when base is a valid radix in 2..36.
- `func digit_value(b: int) int` — Pure helper: decodes an ASCII byte into its digit value (0..35), or -1 if not alphanumeric.
- `func digit_ascii(d: int) int` — Pure helper: encodes a digit value (0..35) to lowercase ASCII byte, or 63 ('?') if invalid.
- `func apply_sign(neg: bool, mag: int) int` — Pure helper: applies a sign flag to a non-negative magnitude.
- `func parse_int(text: str, base: int) (int, err)` — Parses an integer in the given base (2..36), supporting optional leading +/-.
- `func atoi(text: str) (int, err)` — Parses a base-10 integer string.
- `func format_int(n: int, base: int) (str, err)` — Formats an integer in the given base (2..36), using lowercase letters for digits >= 10.
- `func itoa(n: int) str` — Formats an integer in base 10.
- `func parse_bool(text: str) (bool, err)` — Parses a boolean ("true", "false", "1", "0", "t", "f", "T", "F", "TRUE", "FALSE").
- `func format_bool(flag: bool) str` — Formats a boolean as "true" or "false".
- `func parse_float(text: str) (float, err)` — Parses a floating-point string into an IEEE-754 float.
- `func format_float(x: float) str` — Formats a floating-point value as a string.
- `func quote(text: str) str` — Returns a double-quoted string with backslash escapes for control characters, quotes, and backslashes.
- `func unquote(text: str) (str, err)` — Unquotes a double-quoted string produced by quote().

## Verified Laws
- `law valid_base_bounds` (L201)
- `law valid_base_rejects_lt2` (L209)
- `law valid_base_rejects_gt36` (L221)
- `law digit_roundtrip_decimal_samples` (L233)
- `law digit_roundtrip_alpha_samples` (L241)
- `law digit_value_decimal_exact` (L249)
- `law digit_value_upper_lower_samples` (L266)
- `law digit_value_invalid_negative` (L274)
- `law apply_sign_false_identity` (L296)
- `law apply_sign_neg_exact` (L303)
- `law apply_sign_involution_samples` (L310)

---

# `std/flag`

Command-line flag parser supporting --flag, --flag=val, -flag, and `--` terminator.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `choice ArgKind` (L7): Classification of a raw CLI argument token.
- `struct FlagSet` (L15): Defined CLI flag set with parsed values and trailing positional arguments.

## Functions
- `func classify_prefix_code(code: int) ArgKind` — Pure helper: maps leading-dash classification code to ArgKind.
- `func classify_arg(token: str) ArgKind` — Classifies a raw CLI token.
- `func is_flag_kind(k: ArgKind) bool` — Pure helper: returns true when token triggers flag parsing.
- `func flag_prefix_len(k: ArgKind) int` — Pure helper: prefix byte count stripped from a flag token.
- `func new(name: str) FlagSet` — Creates an empty FlagSet with the given program or subcommand name.
- `func define_bool(fs: &mut FlagSet, name: str, def: bool, usage: str)` — Registers a boolean flag with a default value and help string.
- `func define_int(fs: &mut FlagSet, name: str, def: int, usage: str)` — Registers an integer flag with a default value and help string.
- `func define_str(fs: &mut FlagSet, name: str, def: str, usage: str)` — Registers a string flag with a default value and help string.
- `func parse(fs: &mut FlagSet, argv: list<str>) err` — Parses argv against registered flags, storing trailing arguments in fs.args.
- `func get_bool(fs: &FlagSet, name: str) bool` — Returns the parsed value of a boolean flag (false if unknown).
- `func get_int(fs: &FlagSet, name: str) int` — Returns the parsed value of an integer flag (0 if unknown).
- `func get_str(fs: &FlagSet, name: str) str` — Returns the parsed value of a string flag ("" if unknown).
- `func rest_args(fs: &FlagSet) list<str>` — Returns the remaining positional arguments after flag parsing.
- `func usage_text(fs: &FlagSet) str` — Renders a human-readable usage summary for all registered flags.

## Verified Laws
- `law flag_prefix_len_bounds` (L198)
- `law flag_prefix_positive_for_flags` (L218)
- `law terminator_not_flag` (L238)
- `law short_and_long_are_flags` (L245)
- `law classify_terminator_and_dash` (L252)
- `law classify_prefix_lengths` (L262)

---

# `std/time`

Wall-clock time, monotonic instants, durations, RFC 3339 calendar formatting, and periodic tickers.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct Instant` (L8): Monotonic timestamp in nanoseconds, immune to wall-clock jumps.
- `struct DateTime` (L13): Civil UTC date and time broken down into calendar components.
- `struct Ticker` (L24): Periodic monotonic ticker firing at fixed intervals.

## Functions
- `func now() (int, err)` — Returns the current Unix wall-clock timestamp in whole seconds.
- `func now_ns() (int, err)` — Returns the current Unix wall-clock timestamp in nanoseconds.
- `func monotonic_ns() (int, err)` — Returns the current monotonic clock reading in nanoseconds.
- `func dur(amount: int, kind: unit) Duration` — Constructs a Duration from an amount and time unit.
- `func sleep(duration: Duration) err` — Sleeps for the specified Duration.
- `func ms(amount: int) Duration` — Convenience helper: milliseconds Duration.
- `func secs(amount: int) Duration` — Convenience helper: seconds Duration.
- `func instant_now() (Instant, err)` — Captures the current monotonic Instant.
- `func elapsed_ns(earlier: int, later: int) int` — Pure helper: non-negative elapsed nanoseconds between two monotonic readings.
- `func since(later: Instant, earlier: Instant) Duration` — Returns the non-negative Duration from earlier to later.
- `func elapsed(start: Instant) (Duration, err)` — Returns the Duration elapsed since start.
- `func is_leap_year(year: int) bool` — Pure helper: returns true when year is a proleptic Gregorian leap year.
- `func days_in_month(year: int, month: int) int` — Pure helper: returns the number of days in (year, month), or 0 for invalid month.
- `func valid_hms(hour: int, minute: int, second: int) bool` — Pure helper: validates basic civil calendar component ranges.
- `func floor_div(a: int, d: int) int` — Floor division by positive divisor d (Euclidean floor).
- `func from_unix(sec: int) DateTime` — Converts Unix seconds since 1970-01-01T00:00:00Z into UTC DateTime (Howard Hinnant algorithm).
- `func to_unix(dt: DateTime) int` — Converts a UTC DateTime into Unix seconds since 1970-01-01T00:00:00Z.
- `func pad2(n: int) str`
- `func pad4(n: int) str`
- `func format_rfc3339(dt: DateTime) str` — Formats a UTC DateTime in RFC 3339 format ("YYYY-MM-DDTHH:MM:SSZ").
- `func parse_rfc3339(text: str) (DateTime, err)` — Parses an RFC 3339 UTC timestamp ("YYYY-MM-DDTHH:MM:SSZ").
- `func ticker_new(interval_ns: int) (Ticker, err)` — Creates a periodic monotonic Ticker with a strictly positive interval in nanoseconds.
- `func ticker_wait(t: &mut Ticker) err` — Waits until the next ticker deadline and advances the schedule.

## Verified Laws
- `law leap_year_div_400` (L233)
- `law century_non_leap` (L240)
- `law days_in_month_bounds` (L247)
- `law feb_leap_vs_common` (L260)
- `law elapsed_ns_exact` (L267)
- `law elapsed_ns_same_is_zero` (L279)
- `law elapsed_ns_additive_samples` (L286)
- `law valid_hms_boundaries` (L295)

---

# `std/fmt`

Text formatting, padding, indentation, integer radix helpers, and printing shortcuts.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func center_left_pad(len: int, width: int) int` — Pure helper: left-padding column count for centering text of length `len` in `width`.
- `func center_right_pad(len: int, width: int) int` — Pure helper: right-padding column count for centering text of length `len` in `width`.
- `func truncate_len(len: int, max_len: int) int` — Pure helper: clamped truncation target length.
- `func pad(text: str, width: int, fill: str) str` — Left-pads text to width bytes using fill (falling back to spaces for remainder).
- `func indent(message: str, width: int) str` — Indents every non-empty line of message by width spaces.
- `func center(text: str, width: int) str` — Centers text within width spaces.
- `func truncate(text: str, max_len: int) str` — Truncates text to at most max_len bytes.
- `func hex(n: int) str` — Formats an integer in lowercase hexadecimal.
- `func bin(n: int) str` — Formats an integer in binary.
- `func pad_int(n: int, width: int) str` — Formats an integer zero-padded to at least width characters.
- `func join_ints(sep: str, xs: &list<int>) str` — Joins a list of integers with sep.
- `func format_kv(pairs: list<(str, str)>) str` — Formats key/value pairs as "k1=v1, k2=v2".
- `func println(line: str) err` — Prints text followed by a newline to stdout.
- `func eprintln(line: str) err` — Prints text followed by a newline to stderr.

## Verified Laws
- `law center_right_pad_exact` (L127)
- `law center_pad_samples` (L141)
- `law center_pad_zero_when_narrow` (L150)
- `law truncate_len_bounds` (L164)
- `law truncate_len_idempotent` (L201)
- `law center_pad_zero_when_fit` (L224)

---

# `std/path`

Slash-separated POSIX path manipulation, normalization, and glob matching.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `choice SegmentKind` (L7): Classification of a single path segment during lexical normalization.

## Functions
- `func classify_segment(seg: str) SegmentKind` — Pure helper: classifies a single path segment.
- `func next_depth(depth: int, is_abs: bool, kind: SegmentKind) int` — Pure helper: computes updated stack depth when normalizing a path segment.
- `func keeps_segment(kind: SegmentKind) bool` — Pure helper: returns true when a segment needs to be emitted onto the normalized stack.
- `func normalize_sep(path: str) str` — Normalizes backslashes to forward slashes.
- `func is_abs(path: str) bool` — Returns true when path starts with '/'.
- `func clean(path: str) str` — Lexically normalizes path, removing redundant slashes, '.', and resolving '..'.
- `func join(a: str, b: str) str` — Joins two path elements and cleans the result.
- `func join_all(parts: list<str>) str` — Joins a list of path elements and cleans the result.
- `func split(path: str) (str, str)` — Splits path into (dir, file) immediately following the final slash.
- `func dir(path: str) str` — Returns all but the last element of path, cleaned.
- `func base(path: str) str` — Returns the last element of path.
- `func ext(path: str) str` — Returns the file name extension (including leading '.'), or "" if none.
- `func has_prefix(path: str, prefix: str) bool` — Returns true when cleaned path has prefix as a leading path component boundary.
- `func match_glob(pattern: str, name: str) (bool, err)` — Linear-time iterative glob matcher supporting '*' (any bytes except '/'), '?' (one non-'/' byte).

## Verified Laws
- `law next_depth_dotdot_positive` (L175)
- `law next_depth_empty_unchanged` (L190)
- `law next_depth_dot_unchanged` (L197)
- `law next_depth_normal_increments` (L204)
- `law next_depth_normal_then_dotdot_samples` (L211)
- `law next_depth_abs_root_dotdot_stays_zero` (L220)
- `law keeps_segment_only_normal` (L227)
- `law classify_special_segments` (L235)

---

# `std/os`

Operating-system files, descriptors, environment variables, directories, and process metadata.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct File` (L12): An open OS file handle.
- `struct FileInfo` (L19): Metadata for a file or directory.

## Functions
- `func o_rdonly() int` — Portable open flags (OR/add together when calling open_file).
- `func o_wronly() int`
- `func o_rdwr() int`
- `func o_creat() int`
- `func o_trunc() int`
- `func o_append() int`
- `func o_excl() int`
- `func seek_set() int` — Seek whence constants.
- `func seek_cur() int`
- `func seek_end() int`
- `func valid_whence(whence: int) bool` — Pure helper: returns true when whence is a valid seek origin (0, 1, or 2).
- `func valid_access_mode(flags: int) bool` — Pure helper: returns true when open access bits (low 2 bits) are valid (1, 2, or 3).
- `func clamp_read_chunk(n: int) int` — Pure helper: clamps read chunk size into [0, 1048576].
- `func open_file(file_path: str, flags: int, mode: int) (File, err)` — Opens a file with explicit portable flags and POSIX permissions mode (e.g. 420 = 0644).
- `func open(file_path: str) (File, err)` — Opens an existing file for reading.
- `func create(file_path: str) (File, err)` — Creates or truncates a file for reading and writing (mode 0644).
- `func read(file: &File, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from an open File. Returns an empty list on EOF.
- `func read_all(file: &File) (list<byte>, err)` — Reads all remaining bytes from an open File until EOF.
- `func write(file: &File, data: list<byte>) (int, err)` — Writes data to an open File, returning the number of bytes written.
- `func write_all(file: &File, data: list<byte>) err` — Writes every byte of data to an open File.
- `func seek(file: &File, offset: int, whence: int) (int, err)` — Seeks to a new offset in an open File.
- `func close(file: &mut File) err` — Closes an open File descriptor.
- `func stat(file_path: str) (FileInfo, err)` — Returns FileInfo metadata for path.
- `func file_stat(file: &File) (FileInfo, err)` — Returns FileInfo metadata for an open File.
- `func read_file(file_path: str) (str, err)` — Reads an entire UTF-8 text file.
- `func read_bytes(file_path: str) (list<byte>, err)` — Reads an entire file as raw bytes.
- `func write_file(file_path: str, content: str) err` — Writes UTF-8 text to a file (creating or truncating it).
- `func write_bytes(file_path: str, data: list<byte>) err` — Writes raw bytes to a file (creating or truncating it).
- `func remove(file_path: str) err` — Removes a file.
- `func rename(from: str, to: str) err` — Atomically renames or replaces a file.
- `func exists(file_path: str) bool` — Returns true when path exists.
- `func mkdir(dir_path: str) err` — Creates a single directory.
- `func mkdir_all(dir_path: str) err` — Creates a directory along with any missing parent directories.
- `func read_dir(dir_path: str) (list<str>, err)` — Lists the sorted entry names inside a directory.
- `func walk(root: str) (list<str>, err)` — Recursively walks a directory tree iteratively, returning all discovered file and directory paths.
- `func remove_all(target: str) err` — Recursively removes a file or directory tree.
- `func getenv(name: str) (opt<str>, err)` — Looks up an environment variable by name.
- `func getenv_or(name: str, fallback: str) str` — Looks up an environment variable, returning fallback if unset or unreadable.
- `func environ() (list<str>, err)` — Returns all environment variables as "KEY=VALUE" entries.
- `func temp_dir() str` — Returns the system temporary directory.
- `func temp_file(prefix: str) (File, err)` — Creates a unique temporary file in temp_dir() with the given filename prefix.
- `func getwd() (str, err)` — Returns the current working directory.
- `func chdir(dir_path: str) err` — Changes the current working directory.
- `func getpid() int` — Returns the current OS process ID.
- `func args() (list<str>, err)` — Returns command-line arguments after the executable name.
- `func exit(code: int) err` — Terminates the current process with exit status code (0..255).

## Verified Laws
- `law seek_constants_valid` (L315)
- `law open_access_modes_valid` (L323)
- `law open_flags_preserve_access` (L331)
- `law clamp_read_chunk_bounds` (L340)
- `law clamp_read_chunk_idempotent` (L357)
- `law valid_whence_rejects_negative` (L374)

---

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

---

# `std/log`

Structured leveled logging to stderr.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `choice Level` (L7): Log severity level ordered from debug (0) to error_level (3).
- `struct Logger` (L15): Structured logger with minimum severity threshold and optional prefix.

## Functions
- `func level_rank(lvl: Level) int` — Pure helper: numeric rank of a severity level (0..3).
- `func level_name(lvl: Level) str` — Pure helper: canonical uppercase label of a severity level.
- `func should_log(min_lvl: Level, lvl: Level) bool` — Pure helper: true when an event at `lvl` passes a logger configured at `min_lvl`.
- `func default_logger() Logger` — Creates a default logger at info level with no prefix.
- `func new(min_level: Level, prefix: str) Logger` — Creates a logger with an explicit minimum level and prefix.
- `func format_entry(lvl: Level, prefix: str, message: str, fields: list<(str, str)>) str` — Formats a structured log line with optional key=value pairs.
- `func emit(logger: &Logger, lvl: Level, message: str, fields: list<(str, str)>) err` — Emits a log entry to stderr if lvl meets logger.min_level.
- `func log_debug(logger: &Logger, message: str) err` — Emits a DEBUG log entry.
- `func log_info(logger: &Logger, message: str) err` — Emits an INFO log entry.
- `func log_warn(logger: &Logger, message: str) err` — Emits a WARN log entry.
- `func log_error(logger: &Logger, message: str) err` — Emits an ERROR log entry.

## Verified Laws
- `law level_rank_bounds` (L93)
- `law should_log_reflexive` (L113)
- `law debug_allows_all_levels` (L133)
- `law error_always_passes_filter` (L153)
- `law should_log_transitive` (L173)
- `law level_order_strict` (L375)

---

# `std/math`

IEEE-754 double-precision math functions and integer arithmetic utilities.

Verified laws (Lean 4.34.0 replayed): **10**

## Functions
- `func pi() float` — Mathematical constants.
- `func tau() float`
- `func half_pi() float`
- `func e() float`
- `func ln2() float`
- `func sqrt2() float`
- `func inf() float` — IEEE-754 special values.
- `func neg_inf() float`
- `func nan() float`
- `func float_to_bits(x: float) int` — Reinterprets a float as its unsigned 64-bit IEEE-754 bit pattern.
- `func bits_to_float(b: int) float` — Reinterprets a 64-bit integer bit pattern as an IEEE-754 float.
- `func from_int(n: int) float` — Converts an integer to the nearest IEEE-754 float.
- `func trunc_int(x: float) (int, err)` — Truncates a finite float toward zero to an integer, returning an error for NaN or +/-Inf.
- `func is_nan(x: float) bool` — Returns true when x is IEEE-754 NaN.
- `func is_inf(x: float) bool` — Returns true when x is +Inf or -Inf.
- `func is_finite(x: float) bool` — Returns true when x is neither NaN nor infinite.
- `func signbit(x: float) bool` — Returns true when the IEEE-754 sign bit of x is set (including -0.0).
- `func copysign(x: float, y: float) float` — Returns a float with the magnitude of x and the sign of y.
- `func abs_int(n: int) int` — Pure integer math helpers (law-verified).
- `func min_int(a: int, b: int) int`
- `func max_int(a: int, b: int) int`
- `func clamp_int(x: int, lo: int, hi: int) int`
- `func sign_int(n: int) int`
- `func abs(x: float) float` — Absolute value of a float (clears sign bit).
- `func min(a: float, b: float) float` — Minimum of two floats (propagating NaN).
- `func max(a: float, b: float) float` — Maximum of two floats (propagating NaN).
- `func clamp(x: float, lo: float, hi: float) float` — Clamps x into [lo, hi].
- `func trunc(x: float) float` — Truncates x toward zero.
- `func floor(x: float) float` — Largest integer <= x as float.
- `func ceil(x: float) float` — Smallest integer >= x as float.
- `func round(x: float) float` — Rounds x to nearest integer, ties away from zero.
- `func fmod(x: float, y: float) float` — Floating-point remainder of x / y.
- `func sqrt(x: float) float` — Double-precision square root using Newton-Raphson iterations from exact exponent seed.
- `func cbrt(x: float) float` — Cube root of x via Newton-Raphson.
- `func hypot(x: float, y: float) float` — Overflow-safe Euclidean distance sqrt(x^2 + y^2).
- `func exp(x: float) float` — Exponential function e^x using range reduction x = k*ln(2) + r, |r| <= ln(2)/2.
- `func ln(x: float) float` — Natural logarithm ln(x) using mantissa extraction + atanh series.
- `func log2(x: float) float` — Base-2 logarithm.
- `func log10(x: float) float` — Base-10 logarithm.
- `func pow(base: float, exponent: float) float` — Power function base^exponent.
- `func trig_reduce(x: float) (float, int)`
- `func sin_poly(r: float) float`
- `func cos_poly(r: float) float`
- `func sin(x: float) float` — Sine of x (radians).
- `func cos(x: float) float` — Cosine of x (radians).
- `func tan(x: float) float` — Tangent of x (radians).
- `func atan(x: float) float` — Arctangent in (-pi/2, pi/2) using double argument reduction + Taylor series.
- `func atan2(y: float, x: float) float` — Two-argument arctangent returning angle in [-pi, pi].
- `func asin(x: float) float` — Arcsine in [-pi/2, pi/2].
- `func acos(x: float) float` — Arccosine in [0, pi].

## Verified Laws
- `law abs_int_cases` (L405)
- `law abs_int_samples` (L417)
- `law abs_int_zero` (L425)
- `law min_int_comm` (L432)
- `law max_int_comm` (L449)
- `law min_plus_max_eq_sum` (L466)
- `law clamp_int_in_bounds` (L478)
- `law clamp_int_idempotent` (L502)
- `law sign_int_bounds` (L526)
- `law sign_times_abs_samples` (L543)

---

# `std/math/rand`

Deterministic pseudo-random number generator (SplitMix64 + Xoshiro256**).

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Rng` (L7): Pseudo-random number generator state.

## Functions
- `func map_mod(raw: int, n: int) int` — Pure helper: maps a raw integer into [0, n) for n > 0.
- `func map_range(raw: int, lo: int, hi: int) int` — Pure helper: maps a non-negative raw integer into [lo, hi) when lo < hi.
- `func nonzero_seed(seed: int) int` — Pure helper: normalizes a seed so state is non-degenerate.
- `func splitmix_step(state: int) (int, int)`
- `func new(seed: int) Rng` — Seeds a deterministic PRNG from seed.
- `func next_u32(r: &mut Rng) int` — Produces the next unsigned 32-bit pseudo-random integer (Xoshiro128**).
- `func next_u53(r: &mut Rng) int` — Produces a non-negative 53-bit pseudo-random integer.
- `func intn(r: &mut Rng, n: int) (int, err)` — Returns a pseudo-random integer uniformly in [0, n), or an error if n <= 0.
- `func range_int(r: &mut Rng, lo: int, hi: int) (int, err)` — Returns a pseudo-random integer in [lo, hi), or an error if hi <= lo.
- `func float64(r: &mut Rng) float` — Returns a pseudo-random float uniformly in [0.0, 1.0).
- `func next_bool(r: &mut Rng) bool` — Returns a pseudo-random boolean.
- `func shuffle_ints(r: &mut Rng, xs: &mut list<int>)` — In-place Fisher-Yates shuffle of an integer list.

## Verified Laws
- `law map_mod_cases` (L111)
- `law map_mod_zero_when_nonpos` (L137)
- `law map_range_samples` (L149)
- `law map_range_empty_returns_lo` (L157)
- `law nonzero_seed_never_zero` (L169)
- `law nonzero_seed_preserves_nonzero` (L181)

---

# `std/encoding/binary`

Fixed-width little-endian, big-endian, and LEB128 varint binary codecs.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func pack_u16_be(b0: int, b1: int) int` — Pure helper: pack/unpack big-endian 16-bit unsigned integer.
- `func pack_u16_le(b0: int, b1: int) int`
- `func zigzag_encode(n: int) int` — Pure helper: zigzag encode/decode for signed varints.
- `func zigzag_decode(u: int) int`
- `func uvarint_len_bound(v: int) int` — Pure helper: byte width required for a non-negative 32-bit unsigned varint.
- `func put_u16_le(v: int) list<byte>` — Encodes an unsigned 16-bit integer in little-endian byte order.
- `func put_u16_be(v: int) list<byte>` — Encodes an unsigned 16-bit integer in big-endian byte order.
- `func put_u32_le(v: int) list<byte>` — Encodes an unsigned 32-bit integer in little-endian byte order.
- `func put_u32_be(v: int) list<byte>` — Encodes an unsigned 32-bit integer in big-endian byte order.
- `func put_u64_le(v: int) list<byte>` — Encodes an unsigned 64-bit integer (0..2^64-1) in little-endian byte order.
- `func put_u64_be(v: int) list<byte>` — Encodes an unsigned 64-bit integer (0..2^64-1) in big-endian byte order.
- `func u16_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 16-bit little-endian integer at offset pos.
- `func u16_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 16-bit big-endian integer at offset pos.
- `func u32_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 32-bit little-endian integer at offset pos.
- `func u32_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 32-bit big-endian integer at offset pos.
- `func u64_le(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 64-bit little-endian integer at offset pos.
- `func u64_be(data: &list<byte>, pos: int) (int, err)` — Reads an unsigned 64-bit big-endian integer at offset pos.
- `func put_uvarint(v: int) (list<byte>, err)` — Encodes a non-negative integer as unsigned LEB128 varint.
- `func uvarint(data: &list<byte>, pos: int) (int, int, err)` — Decodes an unsigned LEB128 varint starting at pos, returning (value, bytes_read, err).
- `func put_varint(v: int) (list<byte>, err)` — Encodes a signed integer using zigzag + LEB128 varint.
- `func varint(data: &list<byte>, pos: int) (int, int, err)` — Decodes a zigzag LEB128 signed varint starting at pos.

## Verified Laws
- `law pack_u16_swap_symmetry` (L179)
- `law zigzag_roundtrip_samples` (L186)
- `law zigzag_zero_is_zero` (L199)
- `law zigzag_neg_one_is_one` (L206)
- `law uvarint_len_bound_range` (L213)
- `law uvarint_len_boundaries` (L245)

---

# `std/encoding/hex`

RFC 4648 hexadecimal encoding and decoding.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func nibble_to_hex(n: int) int` — Pure helper: encodes a 4-bit nibble (0..15) into lowercase ASCII hex byte, or 63 on invalid.
- `func hex_to_nibble(b: int) int` — Pure helper: decodes an ASCII hex byte into 0..15, or -1 if invalid.
- `func encoded_len(n: int) int` — Pure helper: expected encoded byte length for n input bytes.
- `func decoded_len(n: int) int` — Pure helper: expected decoded byte length for n hex chars (or -1 if odd/negative).
- `func encode(data: &list<byte>) str` — Encodes raw bytes to a lowercase hexadecimal string.
- `func encode_str(text: str) str` — Encodes a UTF-8 string's bytes to lowercase hexadecimal.
- `func decode(text: str) (list<byte>, err)` — Decodes a hexadecimal string (uppercase or lowercase) into raw bytes.

## Verified Laws
- `law nibble_roundtrip_all` (L77)
- `law hex_upper_lower_agree` (L86)
- `law hex_rejects_non_hex` (L94)
- `law encoded_len_nonpos_zero` (L102)
- `law decoded_len_odd_invalid` (L114)
- `law encoded_decoded_len_samples` (L131)

---

# `std/encoding/base64`

RFC 4648 Base64 encoding and decoding (Standard, Raw, and URL-safe alphabets).

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func b64_char(v: int, url_safe: bool) int` — Pure helper: encodes a 6-bit value (0..63) in the standard Base64 alphabet.
- `func b64_val(b: int, url_safe: bool) int` — Pure helper: decodes a Base64 ASCII byte into 0..63, or -1 if invalid.
- `func encoded_len(n: int) int` — Pure helper: padded Base64 encoded length for n input bytes.
- `func encode_impl(data: &list<byte>, url_safe: bool, padded: bool) str`
- `func decode_impl(text: str, url_safe: bool, require_pad: bool) (list<byte>, err)`
- `func encode(data: &list<byte>) str` — Encodes bytes using standard RFC 4648 Base64 with '=' padding.
- `func decode(text: str) (list<byte>, err)` — Decodes standard RFC 4648 Base64 (requiring padding).
- `func encode_raw(data: &list<byte>) str` — Encodes bytes using standard Base64 without padding.
- `func decode_raw(text: str) (list<byte>, err)` — Decodes unpadded standard Base64.
- `func encode_url(data: &list<byte>) str` — Encodes bytes using URL-safe Base64 ('-' and '_') with padding.
- `func decode_url(text: str) (list<byte>, err)` — Decodes URL-safe Base64 (padded or unpadded).
- `func encode_raw_url(data: &list<byte>) str` — Encodes bytes using unpadded URL-safe Base64.

## Verified Laws
- `law b64_std_roundtrip_samples` (L157)
- `law b64_url_roundtrip_samples` (L171)
- `law b64_rejects_invalid_chars` (L180)
- `law encoded_len_nonpos_zero` (L188)
- `law encoded_len_samples` (L200)
- `law b64_std_special_chars` (L208)

---

# `std/encoding/csv`

RFC 4180 CSV reader and writer supporting quoted fields and escaped quotes.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_quote_byte(b: int, delim: int) bool` — Pure helper: returns true when a CSV field byte requires double-quoting.
- `func valid_delim(delim: int) bool` — Pure helper: validates delimiter byte (printable ASCII other than quote/CR/LF).
- `func parse(text: str) (list<list<str>>, err)` — Parses RFC 4180 CSV text using comma delimiter into a table of rows.
- `func parse_with_delim(text: str, delim: int) (list<list<str>>, err)` — Parses CSV text using a custom ASCII delimiter byte (e.g. 44 = ',', 9 = TAB).
- `func format_field(cell: str, delim: int) str`
- `func format(rows: &list<list<str>>) str` — Formats rows as RFC 4180 CSV text separated by ',' and LF newlines.

## Verified Laws
- `law comma_and_tab_valid_delims` (L123)
- `law quote_and_newline_always_need_quoting` (L131)
- `law delim_always_needs_quoting` (L138)
- `law plain_ascii_no_quote_comma` (L145)

---

# `std/encoding/toml`

TOML parser and serializer supporting tables, strings, ints, bools, arrays, and inline tables.

Verified laws (Lean 4.34.0 replayed): **5**

## Types
- `choice Value` (L9): A typed TOML value.
- `struct Document` (L18): Parsed TOML document mapping "[section]" -> (key -> Value). Root keys live under section "".
- `choice ValueKind` (L23): Pure value kind tag (map-free for total proof verification).

## Functions
- `func is_bare_key_byte(b: int) bool` — Pure helper: returns true when ASCII byte is allowed in a bare TOML key.
- `func is_scalar_kind(k: ValueKind) bool` — Pure helper: classifies whether a ValueKind is scalar (str, int, bool).
- `func kind_name(k: ValueKind) str` — Pure helper: canonical name of a ValueKind.
- `func is_scalar(v: Value) bool` — Pure helper: classifies whether a Value is a scalar (string, int, bool).
- `func value_kind(v: Value) str` — Pure helper: kind tag string of a TOML Value.
- `func strip_comment(line: str) str`
- `func split_top_level(text: str, sep_byte: int) list<str>`
- `func parse_key(raw: str) (str, err)`
- `func parse_value(raw: str) (Value, err)`
- `func parse(source: str) (Document, err)` — Parses a TOML document into sections and typed Values.
- `func get_str(doc: &Document, section: str, key: str) opt<str>` — Looks up a string value in section/key.
- `func get_int(doc: &Document, section: str, key: str) opt<int>` — Looks up an integer value in section/key.
- `func get_bool(doc: &Document, section: str, key: str) opt<bool>` — Looks up a boolean value in section/key.
- `func get_table(doc: &Document, section: str, key: str) opt<map<str, str>>` — Looks up an inline table value in section/key.
- `func section(doc: &Document, name: str) map<str, Value>` — Returns the sorted section map for section (or empty map if absent).
- `func format_key(k: str) str`
- `func format_tarr(xs: list<str>) str`
- `func format_ttable(m: map<str, str>) str`
- `func format_value(v: Value) str`
- `func stringify(doc: &Document) str` — Serializes a TOML Document deterministically with sorted sections and keys.

## Verified Laws
- `law bare_key_chars_valid` (L391)
- `law scalar_classification_str_int_bool` (L400)
- `law non_scalar_classification` (L408)
- `law value_kind_tags` (L415)
- `law value_kind_total` (L426)

---

# `std/encoding/json`

RFC 8259 JSON encoding, decoding, typed accessors, and pretty-printing.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_json_escape(b: int) bool` — Pure helper: classifies whether an ASCII byte requires escaping inside a JSON string.
- `func depth_delta(is_open: bool, is_close: bool) int` — Pure helper: nesting depth increment for opening/closing JSON container tokens.
- `func parse(text: str) (json, err)` — Parses RFC 8259 JSON text into a closed `json` choice value.
- `func stringify(value: json) (str, err)` — Serializes a `json` value into compact RFC 8259 JSON text.
- `func as_str(v: json) opt<str>` — Extracts a string payload from a `json` value.
- `func as_float(v: json) opt<float>` — Extracts a float payload from a `json` value.
- `func as_int(v: json) opt<int>` — Extracts a truncated integer payload from a `json.jnum` value.
- `func as_bool(v: json) opt<bool>` — Extracts a boolean payload from a `json` value.
- `func as_arr(v: json) opt<list<json>>` — Extracts an array payload from a `json` value.
- `func as_obj(v: json) opt<map<str, json>>` — Extracts an object map payload from a `json` value.
- `func obj_get(v: json, key: str) opt<json>` — Looks up a field on a `json.jobj` value.
- `func from_int(n: int) json` — Convenience helper: creates a `json.jnum` from an integer.
- `func stringify_sorted_obj(entries: map<str, json>) (str, err)` — Serializes a map<str, json> with deterministically sorted keys.

## Verified Laws
- `law json_escape_control_chars` (L129)
- `law json_escape_quote_and_backslash` (L146)
- `law depth_delta_bounds` (L154)
- `law depth_delta_balanced` (L175)

---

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

---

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

---

# `std/compress/gzip`

RFC 1952 GZIP compression/decompression and IEEE 802.3 CRC-32 checksums.

Verified laws (Lean 4.34.0 replayed): **6**

## Functions
- `func valid_gzip_header(id1: int, id2: int, cm: int, flg: int) bool` — Pure helper: validates RFC 1952 gzip header magic bytes (0x1f, 0x8b) and CM=8 (DEFLATE).
- `func isize_mod32(length: int) int` — Pure helper: checks whether gzip header flag bit `bit_mask` is set (for single-bit masks).
- `func min_gzip_len_ok(n: int) bool` — Pure helper: checks minimum gzip stream length (10-byte header + 8-byte trailer = 18 bytes).
- `func crc32_table() list<int>` — Builds the 256-entry IEEE 802.3 CRC-32 lookup table (polynomial 0xEDB88320).
- `func crc32(data: &list<byte>) int` — Computes the IEEE 802.3 CRC-32 checksum of data (standard gzip / PNG / ZIP CRC-32).
- `func compress_level(src: list<byte>, level: int) (list<byte>, err)` — Compresses src into an RFC 1952 GZIP stream at the given level (0..9).
- `func compress(src: list<byte>) list<byte>` — Compresses src into an RFC 1952 GZIP stream at default level 6.
- `func decompress(src: list<byte>) (list<byte>, err)` — Decompresses an RFC 1952 GZIP stream, verifying header, CRC-32, and ISIZE.

## Verified Laws
- `law gzip_magic_valid` (L125)
- `law gzip_rejects_bad_magic` (L133)
- `law gzip_rejects_reserved_flags` (L140)
- `law gzip_rejects_bad_method` (L152)
- `law min_gzip_len_boundary` (L164)
- `law isize_mod32_cases` (L171)

---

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

---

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

---

# `std/crypto/rand`

Cryptographically secure random number generation backed by OS entropy (getrandom / BCrypt / arc4random).

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_byte_count(n: int) bool` — Pure helper: validates requested random byte count (0..1 MiB).
- `func rejection_limit32(bound: int) int` — Pure helper: computes unbiased rejection threshold for uniform [0, bound) sampling from 32-bit words.
- `func bytes(count: int) (list<byte>, err)` — Returns count cryptographically secure random bytes from the OS CSPRNG.
- `func u32() (int, err)` — Returns a cryptographically secure random unsigned 32-bit integer.
- `func u64() (int, err)` — Returns a cryptographically secure random unsigned 64-bit integer.
- `func token_hex(n_bytes: int) (str, err)` — Returns n random bytes formatted as a 2*n character lowercase hexadecimal token.
- `func intn(bound: int) (int, err)` — Returns a uniform CSPRNG integer in [0, bound) using rejection sampling (bound in 1..2^32).

## Verified Laws
- `law valid_byte_count_bounds` (L76)
- `law valid_byte_count_rejects_negative` (L84)
- `law rejection_limit_nonpos_zero` (L96)
- `law rejection_limit_power_of_two_exact` (L108)

---

# `std/crypto/sha256`

FIPS 180-4 SHA-256 cryptographic hash function.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func digest_size() int` — Digest size in bytes (32) and internal block size in bytes (64).
- `func block_size() int`
- `func padded_len(n: int) int` — Pure helper: computes padded SHA-256 message length (multiple of 64 bytes, >= n + 9).
- `func sha256_k() list<int>`
- `func sum(data: &list<byte>) list<byte>` — Computes the 32-byte SHA-256 digest of data.
- `func sum_str(text: str) list<byte>` — Computes the 32-byte SHA-256 digest of a UTF-8 string.
- `func sum_hex(data: &list<byte>) str` — Computes the 64-character lowercase hexadecimal SHA-256 digest of data.
- `func hex_str(text: str) str` — Computes the 64-character lowercase hexadecimal SHA-256 digest of a UTF-8 string.

## Verified Laws
- `law sha256_sizes` (L134)
- `law sha256_padded_len_samples` (L141)
- `law sha256_padded_len_negative_returns_block` (L149)
- `law sha256_padded_len_aligned_case` (L161)

---

# `std/crypto/sha512`

FIPS 180-4 SHA-512 cryptographic hash function using exact unsigned (hi32, lo32) arithmetic.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func digest_size() int` — Digest size in bytes (64) and internal block size in bytes (128).
- `func block_size() int`
- `func padded_len(n: int) int` — Pure helper: computes padded SHA-512 message length (multiple of 128 bytes, >= n + 17).
- `func u64_add(a: (int, int), b: (int, int)) (int, int)`
- `func u64_xor(a: (int, int), b: (int, int)) (int, int)`
- `func u64_and(a: (int, int), b: (int, int)) (int, int)`
- `func u64_not(a: (int, int)) (int, int)`
- `func u64_rotr(a: (int, int), n: int) (int, int)`
- `func u64_shr(a: (int, int), n: int) (int, int)`
- `func sha512_k() list<(int, int)>`
- `func sum(data: &list<byte>) list<byte>` — Computes the 64-byte FIPS 180-4 SHA-512 digest of data.
- `func sum_str(text: str) list<byte>` — Computes the 64-byte SHA-512 digest of a UTF-8 string.
- `func sum_hex(data: &list<byte>) str` — Computes the 128-character lowercase hexadecimal SHA-512 digest of data.
- `func hex_str(text: str) str` — Computes the 128-character lowercase hexadecimal SHA-512 digest of a UTF-8 string.

## Verified Laws
- `law sha512_sizes` (L203)
- `law sha512_padded_len_samples` (L210)
- `law sha512_padded_len_negative_returns_block` (L218)
- `law sha512_padded_len_aligned_case` (L230)

---

# `std/crypto/hmac`

RFC 2104 / RFC 4231 HMAC-SHA256, HMAC-SHA512, constant-time compare, and RFC 5869 HKDF.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func ipad_byte() int` — Pure helper: RFC 2104 ipad (0x36) and opad (0x5c) pad bytes.
- `func opad_byte() int`
- `func valid_hkdf_sha256_len(length: int) bool` — Pure helper: validates HKDF-SHA256 output length (0 <= L <= 255 * 32 = 8160).
- `func hkdf_sha256_blocks(length: int) int` — Pure helper: number of HKDF blocks ceil(L / 32).
- `func equal(a: &list<byte>, b: &list<byte>) bool` — Constant-time equality comparison of two byte slices (prevents MAC timing side-channels).
- `func sum_sha256(key: &list<byte>, message: &list<byte>) list<byte>` — Computes the 32-byte RFC 2104 HMAC-SHA256 MAC of message under key.
- `func hex_sha256(key: &list<byte>, message: &list<byte>) str` — Computes HMAC-SHA256 as a 64-character lowercase hexadecimal string.
- `func sum_sha512(key: &list<byte>, message: &list<byte>) list<byte>` — Computes the 64-byte RFC 2104 HMAC-SHA512 MAC of message under key.
- `func hex_sha512(key: &list<byte>, message: &list<byte>) str` — Computes HMAC-SHA512 as a 128-character lowercase hexadecimal string.
- `func hkdf_extract_sha256(salt: &list<byte>, ikm: &list<byte>) list<byte>` — RFC 5869 HKDF-Extract using SHA-256: PRK = HMAC-SHA256(salt, ikm).
- `func hkdf_expand_sha256(prk: &list<byte>, info: &list<byte>, length: int) (list<byte>, err)` — RFC 5869 HKDF-Expand using SHA-256, producing length bytes of output keying material.

## Verified Laws
- `law hmac_pad_bytes_distinct` (L111)
- `law hkdf_len_bounds` (L118)
- `law hkdf_blocks_samples` (L126)
- `law hkdf_blocks_nonpos_zero` (L135)

---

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

---

# `std/crypto/chacha20`

RFC 8439 ChaCha20 stream cipher, Poly1305 MAC, and ChaCha20-Poly1305 AEAD.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_key_nonce(key_len: int, nonce_len: int) bool` — Pure helper: validates RFC 8439 ChaCha20 key (32 bytes) and nonce (12 bytes) sizes.
- `func pad16_bytes(length: int) int` — Pure helper: Poly1305 16-byte block padding count (0..15).
- `func aead_sealed_len(plain_len: int) int` — Pure helper: AEAD sealed output size = plaintext + 16-byte Poly1305 tag.
- `func quarter_round(st: &mut list<int>, a: int, b: int, c: int, d: int)`
- `func chacha20_block(key: &list<byte>, counter: int, nonce: &list<byte>) list<byte>`
- `func xor_keystream( key:     &list<byte>, nonce:   &list<byte>, counter: int, data:    &list<byte> ) (list<byte>, err)` — Encrypts or decrypts data using RFC 8439 ChaCha20 with a 32-byte key, 12-byte nonce, and initial counter.
- `func le_bytes_to_int(data: &list<byte>, start: int, count: int) int`
- `func poly1305(one_time_key: &list<byte>, msg: &list<byte>) (list<byte>, err)` — Computes the 16-byte RFC 8439 Poly1305 authenticator using exact big-integer arithmetic mod (2^130 - 5).
- `func aead_mac_data(aad: &list<byte>, ct: &list<byte>) list<byte>`
- `func seal( key:       &list<byte>, nonce:     &list<byte>, plaintext: &list<byte>, aad:       &list<byte> ) (list<byte>, err)` — Encrypts and authenticates plaintext with RFC 8439 ChaCha20-Poly1305, returning ciphertext || 16-byte tag.
- `func open( key:        &list<byte>, nonce:      &list<byte>, ciphertext: &list<byte>, aad:        &list<byte> ) (list<byte>, err)` — Authenticates and decrypts RFC 8439 ChaCha20-Poly1305 ciphertext || 16-byte tag.

## Verified Laws
- `law chacha_key_nonce_valid` (L214)
- `law pad16_samples` (L221)
- `law pad16_nonpos_zero` (L229)
- `law chacha_aead_tag_overhead` (L241)

---

# `std/crypto/ed25519`

RFC 7748 X25519 Diffie-Hellman and RFC 8032 Ed25519 digital signatures over Curve25519.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func valid_key_len(n: int) bool` — Pure helper: validates Ed25519 seed/public-key (32 bytes) and signature (64 bytes) lengths.
- `func valid_sig_len(n: int) bool`
- `func clamp_low_byte(b: int) int` — Pure helper: RFC 7748 / RFC 8032 low-byte scalar clamping (clears low 3 bits).
- `func clamp_high_byte(b: int) int` — Pure helper: RFC 7748 / RFC 8032 high-byte scalar clamping (clears bit 7, sets bit 6).
- `func field_p() int`
- `func group_l() int`
- `func curve_d() int`
- `func sqrt_m1() int`
- `func base_x() int`
- `func base_y() int`
- `func mod_norm(x: int, m: int) int`
- `func mod_pow(base: int, exp: int, m: int) int`
- `func mod_inv_p(x: int) int`
- `func le_to_int(bs: &list<byte>, start: int, count: int) int`
- `func int_to_le32(val: int) list<byte>`
- `func x25519(scalar: &list<byte>, u_point: &list<byte>) (list<byte>, err)` — Computes the RFC 7748 X25519 scalar multiplication X25519(scalar, u_point).
- `func x25519_public(private_key: &list<byte>) (list<byte>, err)` — Computes the RFC 7748 X25519 public key corresponding to a 32-byte private key.
- `func point_add(p1: (int, int, int, int), p2: (int, int, int, int)) (int, int, int, int)` — Extended homogeneous point (X, Y, Z, T) on twisted Edwards curve -x^2 + y^2 = 1 + d*x^2*y^2.
- `func point_mul(s: int, pt: (int, int, int, int)) (int, int, int, int)`
- `func base_point() (int, int, int, int)`
- `func point_encode(pt: (int, int, int, int)) list<byte>`
- `func point_decode(enc: &list<byte>) ((int, int, int, int), err)`
- `func expand_seed(seed: &list<byte>) (int, list<byte>)`
- `func public_key(seed: &list<byte>) (list<byte>, err)` — Derives the 32-byte RFC 8032 Ed25519 public key from a 32-byte private seed.
- `func sign(seed: &list<byte>, message: &list<byte>) (list<byte>, err)` — Signs message with a 32-byte Ed25519 private seed, producing a 64-byte RFC 8032 signature.
- `func verify(pub_key: &list<byte>, message: &list<byte>, signature: &list<byte>) (bool, err)` — Verifies a 64-byte RFC 8032 Ed25519 signature against a 32-byte public key and message.

## Verified Laws
- `law ed25519_key_and_sig_sizes` (L316)
- `law clamp_low_byte_samples` (L323)
- `law clamp_high_byte_samples` (L331)
- `law clamp_low_byte_clears_low_bits` (L339)

---

# `std/net`

TCP, UDP, and Unix-domain sockets with non-blocking poll multiplexing.

Verified laws (Lean 4.34.0 replayed): **13**

## Types
- `struct TcpListener` (L9): A listening TCP socket bound to a local IPv4 address and port.
- `struct TcpConn` (L17): A connected TCP stream socket.
- `struct UdpSocket` (L25): A bound UDP datagram socket.
- `struct UnixConn` (L33): A connected Unix-domain stream socket (AF_UNIX).
- `struct Poller` (L40): A Linux epoll event-loop multiplexer descriptor.
- `struct PollEvent` (L46): One readiness event returned by poller_wait.

## Functions
- `func poll_in() int` — Poll event flags matching POSIX POLLIN / POLLOUT / POLLERR / POLLHUP.
- `func poll_out() int`
- `func poll_err() int`
- `func poll_hup() int`
- `func epoll_in() int` — Epoll event flags matching Linux EPOLLIN / EPOLLOUT / EPOLLERR / EPOLLHUP / EPOLLRDHUP.
- `func epoll_out() int`
- `func epoll_err() int`
- `func epoll_hup() int`
- `func epoll_rdhup() int`
- `func epoll_ctl_add() int` — Epoll control operations matching EPOLL_CTL_ADD / EPOLL_CTL_DEL / EPOLL_CTL_MOD.
- `func epoll_ctl_del() int`
- `func epoll_ctl_mod() int`
- `func valid_epoll_op(op: int) bool` — Pure helper: validates epoll_ctl operation code (1=ADD, 2=DEL, 3=MOD).
- `func clamp_epoll_batch(n: int) int` — Pure helper: clamps epoll_wait batch size into [1, 1024] (default 64 when < 1).
- `func normalize_epoll_timeout(ms: int) int` — Pure helper: normalizes negative epoll timeout values to -1 (wait indefinitely).
- `func mask_has_in(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLIN (bit 0) set.
- `func mask_has_out(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLOUT (bit 2) set.
- `func mask_has_err_or_hup(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLERR or EPOLLHUP set.
- `func mask_has_rdhup(mask: int) bool` — Pure helper: returns true when non-negative epoll mask has EPOLLRDHUP (bit 13) set.
- `func shut_rd() int` — Shutdown direction flags (SHUT_RD, SHUT_WR, SHUT_RDWR).
- `func shut_wr() int`
- `func shut_rdwr() int`
- `func valid_bind_port(port: int) bool` — Pure helper: validates TCP/UDP port for bind (0 allows ephemeral OS assignment).
- `func valid_dial_port(port: int) bool` — Pure helper: validates TCP/UDP port for outbound dial/send (1..65535).
- `func valid_ipv4_octet(v: int) bool` — Pure helper: validates an IPv4 octet value (0..255).
- `func valid_shutdown_how(how: int) bool` — Pure helper: validates shutdown mode (0, 1, or 2).
- `func clamp_backlog(n: int) int` — Pure helper: clamps backlog into [1, 4096].
- `func is_valid_ipv4(text: str) bool` — Validates dotted-quad IPv4 string ("a.b.c.d").
- `func parse_host_port(addr: str) (str, int, err)` — Splits "host:port" into (host, port).
- `func listen_tcp(host: str, port: int) (TcpListener, err)` — Opens a TCP listening socket on host:port (port 0 chooses an available ephemeral port).
- `func accept(listener: &TcpListener) (TcpConn, err)` — Accepts one incoming TCP connection on listener.
- `func close_listener(listener: &mut TcpListener) err` — Closes a TcpListener.
- `func dial_tcp(host: str, port: int) (TcpConn, err)` — Connects to a remote TCP server at host:port.
- `func tcp_read(conn: &TcpConn, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from a TCP connection (empty list indicates peer EOF).
- `func tcp_read_exact(conn: &TcpConn, n: int) (list<byte>, err)` — Reads exactly n bytes from a TCP connection, returning an error if EOF occurs early.
- `func tcp_write(conn: &TcpConn, data: list<byte>) (int, err)` — Writes data to a TCP connection, returning bytes written.
- `func tcp_write_all(conn: &TcpConn, data: &list<byte>) err` — Writes every byte in data to a TCP connection.
- `func tcp_shutdown(conn: &TcpConn, how: int) err` — Shuts down read, write, or both halves of a TCP connection.
- `func tcp_close(conn: &mut TcpConn) err` — Closes a TCP connection.
- `func bind_udp(host: str, port: int) (UdpSocket, err)` — Binds a UDP socket on host:port (port 0 assigns an ephemeral port).
- `func udp_send_to(sock: &UdpSocket, ip: str, port: int, data: list<byte>) (int, err)` — Sends a UDP datagram to ip:port.
- `func udp_recv_from(sock: &UdpSocket, max_len: int) (list<byte>, str, int, err)` — Receives one UDP datagram, returning (payload, peer_ip, peer_port, err).
- `func udp_close(sock: &mut UdpSocket) err` — Closes a UDP socket.
- `func dial_unix(socket_path: str) (UnixConn, err)` — Connects to a Unix-domain stream socket (prefix '@' for Linux abstract namespace).
- `func unix_read(conn: &UnixConn, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from a Unix-domain stream socket.
- `func unix_read_exact(conn: &UnixConn, n: int) (list<byte>, err)` — Reads exactly n bytes from a Unix-domain stream socket.
- `func unix_write_all(conn: &UnixConn, data: &list<byte>) err` — Writes all bytes in data to a Unix-domain stream socket.
- `func unix_close(conn: &mut UnixConn) err` — Closes a Unix-domain socket.
- `func poll_fd(fd: int, events: int, timeout_ms: int) (int, err)` — Polls a single raw socket descriptor with timeout_ms (< 0 waits indefinitely).
- `func poll_many(fds: list<int>, events: list<int>, timeout_ms: int) (list<int>, err)` — Polls multiple raw socket descriptors with timeout_ms, returning revents for each.
- `func set_nonblocking(fd: int, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a raw socket descriptor.
- `func set_listener_nonblocking(listener: &TcpListener, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a TcpListener.
- `func set_conn_nonblocking(conn: &TcpConn, nonblocking: bool) err` — Enables or disables O_NONBLOCK on a TcpConn.
- `func accept_nb(listener: &TcpListener) (TcpConn, bool, err)` — Non-blocking accept returning (conn, has_conn, err); has_conn == false with noerr means EAGAIN.
- `func tcp_read_nb(conn: &TcpConn, max_len: int) (list<byte>, bool, bool, err)` — Non-blocking read returning (bytes, would_block, eof, err).
- `func tcp_write_nb(conn: &TcpConn, data: list<byte>) (int, bool, err)` — Non-blocking write returning (bytes_sent, would_block, err).
- `func poller_new() (Poller, err)` — Creates a new Linux epoll event-loop Poller.
- `func poller_add(p: &Poller, fd: int, events: int, token: int) err` — Registers fd with events and opaque user token on poller p.
- `func poller_mod(p: &Poller, fd: int, events: int, token: int) err` — Updates the interest mask and user token for fd on poller p.
- `func poller_del(p: &Poller, fd: int) err` — Removes fd from poller p.
- `func poller_wait(p: &Poller, max_events: int, timeout_ms: int) (list<PollEvent>, err)` — Waits for up to max_events ready events (timeout_ms < 0 waits indefinitely).
- `func poller_close(p: &mut Poller) err` — Closes a Poller (idempotent).

## Verified Laws
- `law bind_port_allows_ephemeral_zero` (L445)
- `law dial_port_rejects_zero` (L453)
- `law dial_port_implies_bind_port` (L461)
- `law ipv4_octet_bounds` (L485)
- `law shutdown_constants_valid` (L493)
- `law clamp_backlog_bounds` (L501)
- `law epoll_op_valid_range` (L518)
- `law clamp_epoll_batch_bounds` (L523)
- `law normalize_epoll_timeout_bounds` (L527)
- `law epoll_mask_in_flag` (L531)
- `law epoll_mask_out_flag` (L536)
- `law epoll_mask_err_hup_flags` (L541)
- `law epoll_mask_rdhup_flag` (L547)

---

# `std/net/url`

RFC 3986 URL parsing, percent-encoding, query string codecs, and serialization.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Url` (L11): Parsed URL components.

## Functions
- `func is_unreserved(b: int) bool` — Pure helper: returns true when ASCII byte b is an RFC 3986 unreserved character.
- `func default_port(scheme: str) int` — Pure helper: returns default port for well-known schemes (80 for http, 443 for https, 0 otherwise).
- `func encoded_byte_width(b: int) int` — Pure helper: percent-encoded output length of a single byte (1 if unreserved, 3 if escaped).
- `func escape(text: str) str` — Percent-encodes text according to RFC 3986 (leaving unreserved characters untouched).
- `func unescape_mode(text: str, query_mode: bool) (str, err)` — Decodes a percent-encoded string (also converting '+' to space when query_mode is true).
- `func unescape(text: str) (str, err)` — Decodes an RFC 3986 percent-encoded string.
- `func parse(raw: str) (Url, err)` — Parses an HTTP/HTTPS or relative URL into a Url struct.
- `func format(u: &Url) str` — Serializes a Url struct back into canonical URL string form.
- `func parse_query(query: str) (map<str, str>, err)` — Parses an application/x-www-form-urlencoded query string into a key->value map.
- `func encode_query(params: &map<str, str>) str` — Deterministically encodes a query parameter map in sorted key order.

## Verified Laws
- `law default_ports_standard` (L190)
- `law unreserved_alpha_digits` (L197)
- `law unreserved_symbols_and_reserved` (L205)
- `law encoded_byte_width_bounds` (L213)
- `law encoded_byte_width_samples` (L225)
- `law encoded_byte_width_ge_one` (L232)

---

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

---

# `std/net/http`

RFC 9110 / RFC 9112 HTTP/1.1 client and server with keep-alive, chunked transfer, cookies, gzip, and SSE.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct Request` (L13): Parsed HTTP/1.1 request.
- `struct Response` (L24): HTTP/1.1 response.

## Functions
- `func valid_status(code: int) bool` — Pure helper: validates HTTP status code range (100..599).
- `func is_success_status(code: int) bool` — Pure helper: returns true for 2xx successful HTTP status codes.
- `func is_safe_method(method: str) bool` — Pure helper: returns true for standard HTTP methods.
- `func status_text(code: int) str` — Pure helper: returns RFC 9110 reason phrase for common HTTP status codes.
- `func crlf() str`
- `func header_get(headers: &map<str, str>, name: str) str` — Looks up an HTTP header case-insensitively (keys are normalized lowercase).
- `func header_set(headers: &mut map<str, str>, name: str, value: str)` — Sets a normalized lowercase HTTP header.
- `func text_response(status: int, body: str) Response` — Constructs a plain-text HTTP Response.
- `func json_response(status: int, json_body: str) Response` — Constructs a JSON HTTP Response.
- `func html_response(status: int, html_body: str) Response` — Constructs an HTML HTTP Response.
- `func gzip_response(resp: Response) Response` — Compresses a Response body with gzip and sets Content-Encoding: gzip.
- `func format_sse(event_name: str, data: str) str` — Formats a Server-Sent Events (SSE) message frame.
- `func parse_cookies(cookie_header: str) map<str, str>` — Parses an HTTP Cookie header ("a=1; b=2") into a map.
- `func find_header_end(buf: &list<byte>) int`
- `func parse_request(raw: &list<byte>) (Request, err)` — Parses a raw HTTP/1.1 request byte buffer into a Request struct.
- `func decode_chunked(raw: &list<byte>) (list<byte>, err)` — Decodes an HTTP/1.1 chunked transfer-encoded body.
- `func read_request(conn: &net::TcpConn, leftover: &mut list<byte>) (Request, bool, err)` — Reads one complete HTTP/1.1 request from a TcpConn (supporting Content-Length and keep-alive buffer).
- `func format_response(resp: &Response, keep_alive: bool) list<byte>` — Serializes an HTTP/1.1 Response into wire bytes with Content-Length and deterministic header order.
- `func write_response(conn: &net::TcpConn, resp: &Response, keep_alive: bool) err` — Writes a serialized HTTP/1.1 Response to conn.
- `func wants_keep_alive(req: &Request) bool` — Returns true when an HTTP/1.1 request allows persistent keep-alive connections.
- `func format_request( method:     str, host_hdr:   str, path_query: str, headers:    &map<str, str>, body:       &list<byte> ) list<byte>` — Formats an outbound HTTP/1.1 client request.
- `func parse_response(raw: &list<byte>) (Response, err)` — Parses an HTTP/1.1 response from raw wire bytes (handling Content-Length and chunked transfer).
- `func close_tcp_err(conn: &mut net::TcpConn, problem: err) err`
- `func do_request( method:  str, raw_url: str, headers: map<str, str>, body:    list<byte> ) (Response, err)` — Performs an HTTP/1.1 request to raw_url (http://host:port/path?query) and returns the Response.
- `func get(raw_url: str) (Response, err)` — Performs an HTTP/1.1 GET request.
- `func post(raw_url: str, content_type: str, body: list<byte>) (Response, err)` — Performs an HTTP/1.1 POST request with Content-Type and body.

## Verified Laws
- `law status_code_bounds` (L411)
- `law success_status_range` (L419)
- `law success_implies_valid_status` (L427)
- `law safe_methods_readonly` (L456)
- `law status_text_standard` (L464)
- `law status_invalid_lt_100` (L472)

---

# `std/regexp`

Linear-time Thompson NFA regular expression engine (guaranteed O(n * m), zero backtracking).

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct State` (L9): NFA instruction opcodes:
- `struct CharClass` (L17): Character class matcher storing negated flag and inclusive ASCII ranges (lo, hi).
- `struct Regex` (L23): Compiled Thompson NFA regular expression.

## Functions
- `func valid_opcode(op: int) bool` — Pure helper: validates NFA opcode tag (0..7).
- `func in_range(b: int, lo: int, hi: int) bool` — Pure helper: checks whether byte b matches inclusive range [lo, hi].
- `func apply_negation(matched: bool, negated: bool) bool` — Pure helper: applies optional negation to a character class match result.
- `func is_word_digit(b: int) bool` — Pure helper: checks whether byte b is a regex ASCII digit ('0'..'9').
- `func is_word_byte(b: int) bool` — Pure helper: checks whether byte b is a regex word byte ([A-Za-z0-9_]).
- `func is_ws_byte(b: int) bool` — Pure helper: checks whether byte b is regex whitespace (space/tab/LF/CR).
- `func tokenize(pattern: str) (list<(int, int)>, list<CharClass>, err)` — Parser tokens: kind: 0=lit, 1=any, 2=class, 3=lparen, 4=rparen, 5=alt, 6=star, 7=plus,
- `func can_end_atom(k: int) bool`
- `func can_start_atom(k: int) bool`
- `func insert_concats(toks: &list<(int, int)>) list<(int, int)>`
- `func prec(k: int) int`
- `func to_postfix(toks: &list<(int, int)>) (list<(int, int)>, err)`
- `func patch_list(states: &mut list<State>, outs: list<(int, int)>, target: int)`
- `func compile(pattern: str) (Regex, err)` — Compiles a regular expression pattern into a linear-time Thompson NFA.
- `func add_state( re:    &Regex, list:  &mut list<int>, marks: &mut list<int>, gen:   int, sid:   int, pos:   int, n:     int )`
- `func class_matches(cls: &CharClass, b: int) bool`
- `func match_at(re: &Regex, bs: &list<byte>, start_pos: int) (int, bool)` — Attempts a leftmost-longest match starting at start_pos, returning (end_pos, matched).
- `func find(re: &Regex, text: str) (int, int, bool)` — Finds the first match of re anywhere in text, returning (start, end, matched) in O(n * m) time.
- `func is_match(re: &Regex, text: str) bool` — Returns true when re matches anywhere inside text.
- `func find_all(re: &Regex, text: str) list<str>` — Finds all non-overlapping matches of re in text.
- `func replace_all(re: &Regex, text: str, replacement: str) str` — Replaces every non-overlapping match of re in text with replacement.

## Verified Laws
- `law opcode_bounds` (L518)
- `law apply_negation_involution` (L525)
- `law apply_negation_false_identity` (L539)
- `law in_range_singleton` (L546)
- `law word_digit_implies_word_byte` (L553)
- `law ws_bytes_standard` (L570)

---

# `std/html`

HTML escaping, entity unescaping, and safe markup helpers.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_html_escape(b: int) bool` — Pure helper: returns true when ASCII byte must be HTML-escaped (& < > " ').
- `func escaped_byte_len(b: int) int` — Pure helper: escaped entity byte length for an ASCII byte.
- `func escape(text: str) str` — Escapes HTML special characters (&, <, >, ", ') to prevent XSS injection.
- `func unescape(text: str) str` — Unescapes standard named/numeric HTML entities (&amp;, &lt;, &gt;, &quot;, &#39;, &#x27;).
- `func element(tag_name: str, inner_text: str) str` — Wraps escaped inner content inside an HTML element tag.
- `func strip_tags(text: str) str` — Strips HTML tags from text, returning plain text content.

## Verified Laws
- `law html_special_chars_escaped` (L84)
- `law html_plain_ascii_unescaped` (L92)
- `law escaped_byte_len_bounds` (L100)
- `law escaped_entity_lengths_exact` (L132)

---

# `std/template`

Logic-less HTML and text template renderer ({{ key }}, {{{ raw }}}, {{#if key}}...{{/if}}).

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `choice TagKind` (L7): Classification of a template substitution directive.

## Functions
- `func outputs_value(k: TagKind) bool` — Pure helper: returns true when a tag kind produces output from a context variable.
- `func auto_escapes(k: TagKind) bool` — Pure helper: returns true when a tag kind auto-escapes HTML output.
- `func is_truthy(val: str) bool` — Pure helper: truthiness check for template conditionals (non-empty and not "false"/"0").
- `func render_impl(tmpl: str, ctx: &map<str, str>, html_mode: bool) (str, err)`
- `func all_true(flags: &list<bool>) bool`
- `func render_html(tmpl: str, ctx: &map<str, str>) (str, err)` — Renders an HTML template with automatic HTML escaping on `{{ key }}` and raw output on `{{{ key }}}`.
- `func render_text(tmpl: str, ctx: &map<str, str>) (str, err)` — Renders a plain-text template without HTML escaping.

## Verified Laws
- `law auto_escape_only_escaped_tag` (L111)
- `law auto_escape_implies_outputs_value` (L119)
- `law truthy_standard_values` (L139)
- `law control_tags_emit_no_value` (L147)

---

# `std/testing`

Table-driven test assertions, failure reporting, and microbenchmark timing helpers.

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct T` (L9): Test context accumulating assertion pass counts and failure diagnostics.

## Functions
- `func total_checks(passed: int, failed: int) int` — Pure helper: total assertions executed (passed + failed).
- `func suite_passed(failed: int) bool` — Pure helper: true when zero assertions failed.
- `func suite_exit_code(failed: int) int` — Pure helper: exit status for a test suite (0 on pass, 1 on failure).
- `func new(suite: str) T` — Creates a new test context for suite.
- `func fail(t: &mut T, msg: str)` — Records an explicit failure message.
- `func assert_true(t: &mut T, label: str, cond: bool)` — Asserts that cond is true.
- `func assert_eq_int(t: &mut T, label: str, got: int, want: int)` — Asserts two integers are equal.
- `func assert_eq_str(t: &mut T, label: str, got: str, want: str)` — Asserts two strings are equal.
- `func assert_eq_bool(t: &mut T, label: str, got: bool, want: bool)` — Asserts two booleans are equal.
- `func assert_eq_bytes(t: &mut T, label: str, got: &list<byte>, want: &list<byte>)` — Asserts two byte lists are identical.
- `func assert_noerr(t: &mut T, label: str, problem: err)` — Asserts that problem == noerr.
- `func assert_err(t: &mut T, label: str, problem: err)` — Asserts that problem != noerr.
- `func ok(t: &T) bool` — Returns true when no failures were recorded.
- `func finish(t: &T) err` — Prints a summary and returns noerr on pass, or an error listing all failures.
- `func bench_once(f: func()) (int, err)` — Measures elapsed monotonic nanoseconds for one invocation of f().

## Verified Laws
- `law total_checks_comm` (L133)
- `law suite_exit_code_matches_pass` (L140)
- `law suite_exit_code_binary` (L152)
- `law zero_failures_passes` (L164)

---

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

---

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

---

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
