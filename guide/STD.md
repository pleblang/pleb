# Standard library

Pleb bundles 59 `std/*` modules with 326 Lean-replayed laws. Full API docs are at [`/pkg/`](https://pleblang.org/pkg/) and via `pleb doc --std`. On `v0.9`, `std/os` and `std/net` (TCP, UDP, `poll`, `http`, `tls`) work natively on `linux-x86_64` and `windows-x86_64` (with `macos-aarch64` and `macos-x86_64` Tier 1 landing in `v0.9.x` before `v1.0`); `epoll`, Unix-domain sockets, and X11 `window` remain Linux-only on Windows.

## `std` (prelude)

Available without import.

| Item | Type | Description |
| --- | --- | --- |
| `noerr` | `err` | success value |
| `error(fmt, ...)` | `err` | construct a failure with printf-style formatting |
| `opt.none` | `opt<T>` | absent value |
| `opt.some(v)` | `opt<T>` | present value |
| `.is_some` | field on `opt` | `bool` |
| `.value` | field on `opt` | contained value (accessible inside `if o.is_some`) |
| `v.clone()` | same as `v` | deep copy |
| `join(f, g, ...)` | composition of fallible functions | see GUIDE.md |

## `std/io`

| Function | Signature | Description |
| --- | --- | --- |
| `print` | `(str) err` | write line to stdout |
| `eprint` | `(str) err` | write line to stderr |
| `input` | `() (str, err)` | read one line from stdin |
| `read_file` | `(str) (str, err)` | read whole UTF-8 file |
| `read_bytes` | `(str) (list<byte>, err)` | read raw bytes |
| `write_file` | `(str, str) err` | create or truncate file |
| `create_bytes` | `(str, list<byte>) err` | create new binary file (fails if path exists) |
| `create_executable` | `(str, list<byte>) err` | create binary file (executable bit on Unix) |
| `append_file` | `(str, str) err` | append to file |
| `exists` | `(str) bool` | path exists |
| `canonical_file` | `(str) (opt<str>, err)` | resolve regular file to absolute path |
| `remove` | `(str) err` | delete file |
| `rename` | `(str, str) err` | rename or replace on same filesystem |
| `create_dir` | `(str) err` | create directory |
| `remove_dir` | `(str) err` | delete empty directory |
| `list_dir` | `(str) (list<str>, err)` | sorted directory entries without `.` and `..` |
| `kind` | `(str, bool) str` | `"file"`, `"dir"`, `"link"`, `"other"`, or `""`; `true` follows symlinks |

## `std/process`

| Function | Signature | Description |
| --- | --- | --- |
| `args` | `() (list<str>, err)` | command-line arguments after executable name |
| `paths` | `(str) (list<str>, err)` | platform-separated path list from environment variable |
| `current_dir` | `() (str, err)` | current working directory |
| `run` | `(str, list<str>) (int, err)` | run child process inheriting stdio and return exit code |
| `output` | `(str, list<str>) (int, str, str, err)` | run child process capturing stdout and stderr |
| `exit` | `(int) err` | exit with status `0..255` (returns `err` if out of range) |

## `std/list`

`list<T>` is an ordered growable sequence owning its elements. Out-of-bounds indexing and slicing abort; use `.get(i)` for checked access.

| Method | Signature | Description |
| --- | --- | --- |
| `push` | `xs.push(v: T)` | append (moves `v` in) |
| `pop` | `xs.pop() opt<T>` | remove and return last element |
| `head` | `xs.head() opt<T>` | first element without removal |
| `len` | `xs.len() int` | element count |
| `get` | `xs.get(i: int) opt<T>` | bounds-checked access |
| `contains` | `xs.contains(v: T) bool` | membership via `==` |
| `slice` | `xs.slice(a: int, b: int) list<T>` | copy of `xs[a:b]` |
| `map` | `xs.map(f: func(T) U) list<U>` | transform each element |
| `filter` | `xs.filter(p: func(T) bool) list<T>` | keep matching elements |
| `reduce` | `xs.reduce(z: U, f: func(U, T) U) U` | fold |
| `sum` | `xs.sum() int` | sum of integer elements |
| `reverse` | `xs.reverse()` | in-place reversal |
| `sort` | `xs.sort(f: func(T, T) int) err` | stable sort; returns `err` if comparator violates total preorder |
| `sort_ints` | `list::sort_ints(list<int>) list<int>` | ascending integer sort |
| `clone` | `xs.clone() list<T>` | deep copy |

## `std/map`

`map<K, V>` is an open-addressed hash table preserving insertion order.

| Method | Signature | Description |
| --- | --- | --- |
| `get` | `m.get(k: K) opt<V>` | lookup |
| `put` | `m.put(k: K, v: V)` | insert or overwrite |
| `delete` | `m.delete(k: K) opt<V>` | remove and return old value |
| `keys` | `m.keys() list<K>` | all keys |
| `values` | `m.values() list<V>` | all values |
| `len` | `m.len() int` | entry count |
| `clone` | `m.clone() map<K, V>` | deep copy |

## `std/str`

`str` is immutable UTF-8 text. Operations return new strings.

| Method | Signature | Description |
| --- | --- | --- |
| `len` | `s.len() int` | byte length |
| `chars` | `s.chars() list<str>` | Unicode scalar strings |
| `bytes` | `s.bytes() list<byte>` | UTF-8 bytes |
| `slice` | `s.slice(a: int, b: int) str` | byte slice (must lie on UTF-8 boundaries) |
| `split` | `s.split(sep: str) list<str>` | split on separator |
| `join` | `str::join(sep: str, xs: list<str>) str` | join with separator |
| `contains` | `s.contains(sub: str) bool` | substring check |
| `starts_with` | `s.starts_with(p: str) bool` | prefix check |
| `ends_with` | `s.ends_with(p: str) bool` | suffix check |
| `to_int` | `s.to_int() opt<int>` | parse integer |
| `to_float` | `s.to_float() opt<float>` | parse float |
| `to_upper` | `s.to_upper() str` | Unicode uppercase |
| `to_lower` | `s.to_lower() str` | Unicode lowercase |
| `trim` | `s.trim() str` | strip surrounding whitespace |
| `repeat` | `s.repeat(n: int) str` | repeat `n` times |

`int.to_byte()` returns `opt<byte>` when the value is in `0..255`.

## `std/time`

| Item | Signature | Description |
| --- | --- | --- |
| `now` | `() (int, err)` | Unix epoch seconds |
| `now_ns` | `() (int, err)` | Unix epoch nanoseconds |
| `sleep` | `(dur) err` | sleep for duration |
| `dur` | `dur(int, unit)` | duration value |
| `unit` | `choice { ns, us, ms, s, min, hr }` | time units |

## `std/sync` and `std/task`

| Item | Signature | Description |
| --- | --- | --- |
| `sync::channel` | `channel<T>(buf: int) channel<T>` | bounded channel |
| `ch.send` | `(v: T) err` | send (moves `v`; `err` if closed) |
| `ch.recv` | `() (T, err)` | receive until value or close |
| `ch.close` | `() err` | close channel |
| `ch.open` | `() bool` | open flag |
| `ch.len` | `() int` | buffered count |
| `sync::spawn` | `(func(...), args...) handle<R>` | spawn OS thread |
| `task::spawn` | `(func(...), args...) handle<R>` | spawn cooperative task on worker pool |
| `task::yield_now` | `()` | yield current task |
| `task::workers` | `() int` | active OS worker count |
| `h.join` | `() (value, err)` | wait for thread or task |

`std/sync` also exports `Semaphore`, `Mutex`, `WaitGroup`, and `Once`.

## `std/hash`

Non-cryptographic per-process hashes (`hash_str`, `hash_int`, `hash_bytes`). For cryptographic hashing, MACs, AEAD, and signatures use `std/crypto/{sha256,sha512,hmac,aes,chacha20,ed25519,p256}`.

## `std/json`

`json` is a closed choice (`jnull`, `jbool(bool)`, `jnum(float)`, `jstr(str)`, `jarr(list<json>)`, `jobj(map<str, json>)`). `json::parse(str)` returns `(json, err)`; `json::stringify(json)` returns `(str, err)` and rejects NaN and infinity.

## `std/fmt`

`fmt::sprintf(fmt, ...)` returns `(str, err)`, `fmt::pad(s, n, c)` left-pads without splitting UTF-8 characters, and `fmt::indent(s, n)` indents every line by `n` spaces.

## Local and remote packages

Create a `pleb.toml` manifest with `[package]` and `[deps]`, or run `pleb init example.com/org/app` for a v2 module using `pleb get` and `pleb mod {tidy,verify,vendor,graph,why}`. Local search paths come from `pleb.toml`, `-l dir`, and `PLEB_PATH`.
