# Pleb Language Guide

Pleb is a statically typed, self-hosted compiled language. It uses move-by-default ownership with scoped borrows over copy-on-write storage, explicit `(value, err)` error handling, an acyclic call graph (no recursion), canonical formatting (`pleb fmt`), and loop-free `law` declarations whose certificates replay in Lean `4.34.0`.

The compiler emits native ELF64 and PE32+ binaries directly with no LLVM, C compiler, or external linker (direct syscalls on Linux; system DLL imports on Windows). `v0.9` supports `linux-x86_64` and `windows-x86_64`. macOS (`macos-aarch64`, `macos-x86_64`) Tier 1 support and further deterministic IR VM (`--vm`) optimizations are targeted for `v0.9.x` before `v1.0`, with `linux-aarch64` Tier 1 planned for `v1.0`.

## Hello, world

```pleb
import std/io

func main() err {
    return io::print("hello, world")
}
```

Compile and run:

```sh
pleb build -O2 main.pleb -o hello
./hello
```

## Types

Every value has a concrete static type.

### Primitives

| Type | Description | Example |
| --- | --- | --- |
| `int` | Arbitrary-precision signed integer (inline `i64` fast path, bignum promotion on overflow) | `42`, `-1`, `0xff` |
| `float` | IEEE 754 double-precision floating point | `3.14`, `1e10` |
| `bool` | Boolean value | `true`, `false` |
| `byte` | Unsigned 8-bit integer | `0x00`, `0xff` |
| `str` | Immutable UTF-8 text (escapes `\"`, `\\`, `\n`, `\r`, `\t`) | `"hi"`, `"a\nb"` |
| `err` | Error value | `noerr`, `error("x")` |

### Compound types

Tuples, `struct` products, and `choice` sum types can be exported across modules:

```pleb
type Point = (int, int)

struct User {
    name: str,
    age:  int,
}

choice Shape {
    circle(int),
    rect(int, int),
}

func area(s: Shape) int {
    return case s {
        circle(r)  => r * r * 314 / 100,
        rect(w, h) => w * h,
    }
}
```

### Built-in containers

There are no user-defined generics. Concrete container types are built in:

```pleb
func container_demo() int {
    xs: list<int> = [1, 2, 3]
    m := map<str, int>{"a": 1, "b": 2}
    found := m.get("a")
    val := if found.is_some { found.value } else { 0 }
    return xs.len() + val
}
```

- `list<T>`: value-semantic dynamic array (`push`, `pop`, `len`, `get`, `slice`, `clone`).
- `map<K, V>`: open-addressed hash table (`put`, `get`, `delete`, `keys`, `len`).
- `opt<T>`: optional value (`opt.none`, `opt.some(v)`, `.is_some`, `.value` inside `if o.is_some`).
- `channel<T>` and `handle<T>`: typed channels and thread/task join handles (`std/sync`, `std/task`).

## Ownership and borrowing

Each binding owns its value logically, backed by copy-on-write reference-counted storage with compile-time borrow checking (proved in Lean `S1Composition.lean`) and `-O2` RC/`unique()` elision when values are unaliased.

### Move by default and `.clone()`

```pleb
import std/io

func move_demo() err {
    x := "hello"
    y := x.clone()
    z := x
    # x is moved; reading x here raises E038
    return io::print(y + " " + z)
}
```

### Borrowing (`&T` and `&mut T`)

At any program point a value has an owner, one `&mut` borrow, or any number of `&` borrows. References cannot be stored in structs (`E033`) or returned from functions (`E034`), so no lifetime annotations are needed. Temporaries cannot be borrowed (`E035`); bind them to a local variable first.

```pleb
struct Counter {
    count: int,
}

func peek(c: &Counter) int {
    return c.count.clone()
}

func bump(c: &mut Counter) {
    c.count = c.count + 1
}

func borrow_demo() int {
    c := Counter{count: 0}
    bump(&mut c)
    return peek(&c)
}
```

## Error handling

Recoverable failures use `err` as the final return value. Every `err` binding must be compared against `noerr` or returned in the same block (`E005`). There are no exceptions. Out-of-bounds list and slice accesses abort at runtime.

```pleb
func safe_div(a: int, b: int) (int, err) {
    if b == 0 {
        return 0, error("division by zero")
    }
    return a / b, noerr
}

func run_div(x: int) (int, err) {
    q, problem := safe_div(x, 2)
    if problem != noerr { return 0, problem }
    return q + 1, noerr
}
```

Division and remainder (`/`, `%`) on `int` and `byte` require a nonzero literal or a zero-checked bare local variable (`E014`).

## Control flow and loops

Pleb provides `for` loops (`for init; cond; step`, `for cond`, `for`, `for x in xs`, `for k, v in m`), `if` / `else if` / `else` (usable as an expression when `else` is present), `break`, and `continue`.

```pleb
func sum_squares(n: int) int {
    total := 0
    for i := 0; i < n; i = i + 1 {
        total = total + i.clone() * i
    }
    return total
}
```

Recursion is disallowed (`E106`). Call graphs are acyclic so compile-time checks terminate and inlining stays bounded.

## Functions and lambdas

Functions are first-class values (`func(int) int`). Anonymous functions cannot capture outer variables.

```pleb
func apply(f: func(int) int, x: int) int {
    return f(x)
}

func demo_apply() int {
    return apply(func(n: int) int { return n * 2 }, 21)
}
```

## Laws

Loop-free functions without `map` types (`E208`, `E209`) can be paired with `law` declarations that hold across all inputs at compile time. Run `pleb test` to execute both `law` checks and runtime `test_*()` functions together.

```pleb
func max_int(a: int, b: int) int {
    return if a >= b { a } else { b }
}

law max_int_commutes(a: int, b: int) {
    max_int(a, b) == max_int(b, a)
}
```

See [LAWS.md](LAWS.md) for everyday examples. When a law needs structural induction, lemma reuse, or manual case splits, see [PROOFS.md](PROOFS.md).

## Concurrency

Threads communicate by moving values over typed `sync::channel<T>(cap)` buffers, started with non-capturing `sync::spawn(fn, args...)`:

```pleb
import std/io
import std/sync

func producer(ch: channel<int>) err {
    for i := 0; i < 4; i = i + 1 {
        serr := ch.send(i.clone())
        if serr != noerr { return serr }
    }
    return ch.close()
}

func main() err {
    ch := sync::channel<int>(4)
    h  := sync::spawn(producer, ch.clone())
    total := 0
    for i := 0; i < 4; i = i + 1 {
        v, rerr := ch.recv()
        if rerr != noerr { return rerr }
        total = total + v
    }
    jerr := h.join()
    if jerr != noerr { return jerr }
    return io::print("total=" + total.to_str())
}
```

`std/sync` also provides `Semaphore`, `Mutex`, `WaitGroup`, and `Once`. `std/task` runs cooperative tasks on a worker pool with `task::spawn(fn, args...)`, returning the same `sync.handle` and yielding on channels, `join()`, `time::sleep()`, and Linux sockets (OS worker threads are used for blocking sockets on Windows).

## Standard library

59 bundled `std/*` modules (328 Lean-replayed laws):

- Core: `std`, `std/io`, `std/process`, `std/list`, `std/map`, `std/sync`, `std/task`, `std/hash`, `std/math/bits`, `std/unicode`, `std/utf8`, `std/bytes`, `std/str`, `std/json`, `std/sort`, `std/slices`, `std/maps`, `std/heap`, `std/strconv`, `std/flag`, `std/time`, `std/fmt`, `std/path`, `std/os`, `std/bufio`, `std/log`, `std/math`, `std/math/rand`.
- Networking, crypto, encodings, archives: `std/net` (TCP/UDP/poll on Linux and Windows; `epoll` and Unix sockets on Linux), `std/net/url`, `std/net/http`, `std/crypto/{rand,sha256,sha512,hmac,aes,chacha20,ed25519,p256,keys,tls}`, `std/encoding/{binary,hex,base64,csv,toml,json}`, `std/compress/{flate,zlib,gzip}`, `std/archive/{tar,zip}`.
- Application and UI: `std/regexp` (Thompson NFA), `std/html`, `std/template`, `std/testing`, `std/image`, `std/image/png`, `std/window` (Linux X11, Windows, and headless RGBA).

See `/pkg/` or run `pleb doc --std` for full signatures.

## CLI and package manager

- `pleb check [-v | --certificates | --lint] [--format text|json] <file.pleb>... | --std`: type, ownership, law, and lint checks.
- `pleb build <file.pleb> [-o out] [-O0|-O1|-O2] [--no-cache] [-l dir]`: compile native executable.
- `pleb run <file.pleb> [args...]`: build and run.
- `pleb fmt <file.pleb>...`: canonical formatter.
- `pleb test [--format text|json] [path...]`: check laws and run `func test_*` functions.
- `pleb lsp`: stdio Language Server Protocol server (diagnostics, hover, definitions, symbols, formatting, quick-fixes).
- `pleb doc [path...] [--std] [--format html|json] [-o path]`: generate HTML or JSON docs.
- `pleb init [--ai] [--claude] [directory | module-path]`: initialize a v1 project or v2 `pleb.toml` module.
- `pleb get <module>[@<version>]` and `pleb mod <tidy|verify|vendor|graph|why <module>>`: Minimal Version Selection with `pleb.sum` (`h1:` and `laws:` entries) and offline `vendor/`. `PLEB_PROXY` defaults to `direct` (Git) and also accepts comma-separated `https://`, `http://`, or `file://` proxies, or `off`. An exact `@<version>` replaces the recorded one, also when it is older. Builds never download: after cloning a project, run `pleb mod verify` first.
