# Pleb

Pleb is a statically typed, self-hosted compiled systems language with ownership and borrowing, explicit `(value, err)` error handling, acyclic call graphs, canonical formatting (`pleb fmt`), and loop-free `law` specifications whose proof certificates replay in Lean `4.34.0`.

[Playground](https://play.pleblang.org) · [Docs & stdlib](https://pleblang.org) · [Quickstart](guide/QUICKSTART.md) · [Benchmarks](docs/BENCHMARKS.md) · [`/llms.txt`](https://pleblang.org/llms.txt)

## Install

Linux and macOS:

```sh
curl -fsSL https://pleblang.org/install.sh | sh
```

Windows (PowerShell):

```powershell
irm https://pleblang.org/install.ps1 | iex
```

Both scripts fetch the latest release archive from [GitHub Releases](https://github.com/pleblang/pleb/releases), verify `SHA256SUMS`, and run `pleb --version`.

## Example

Save as `clamp.pleb`:

```pleb
import std/io

func clamp_nonneg(x: int) int {
    if x < 0 { return 0 }
    return x
}

law clamp_nonneg_ge_zero(x: int) {
    clamp_nonneg(x) >= 0
}

func test_clamp() err {
    if clamp_nonneg(-5) != 0 { return error("expected 0") }
    return noerr
}

func main() err {
    return io::print("ok " + clamp_nonneg(-5).to_str())
}
```

```sh
pleb test clamp.pleb
# PROVED  clamp_nonneg_ge_zero
# PASS    test_clamp
# 1 laws proved, 1 passed, 0 failed

pleb run clamp.pleb
pleb build -O2 clamp.pleb -o clamp
pleb check --lint clamp.pleb
pleb fmt clamp.pleb
```

## Design and trade-offs

- Ownership uses move-by-default semantics with scoped `&` and `&mut` borrows over copy-on-write storage. References cannot be stored in structs (`E033`) or returned from functions (`E034`), so there are no lifetime annotations and no `unsafe` blocks.
- Recoverable failures use `(value, err)` or `err` with mandatory checking in the same block (`E005`). There are no exceptions. Out-of-bounds list and slice accesses abort at runtime. Integer and byte division require a nonzero literal or a zero-checked local variable (`E014`).
- Call graphs are strictly acyclic (`E106`: no recursion), and there are no macros or user-defined generics. Built-in generic types are `list<T>`, `map<K, V>`, `opt<T>`, `channel<T>`, and `handle<T>`.
- `law` blocks verify pure, loop-free functions without `map` types (`E208`, `E209`). Loop-heavy or stateful code is tested with `func test_*()`, and deterministic `--vm` execution adds VM-enforced `check law` and `for`-loop `invariant` checks on top of compile-time Lean-replayed `law`s.
- There is no FFI. The compiler emits native ELF64 and PE32+ executables directly without LLVM, a C compiler, or an external linker (direct syscalls on Linux; system DLL imports on Windows).
- `pleb fmt` enforces a single canonical layout.

## Platform support and roadmap

| Release | Targets & Focus | Notes |
| --- | --- | --- |
| `v0.9` (current) | `linux-x86_64`, `windows-x86_64` | Tier 1 native self-hosted builds, `std/os`, `std/net` (Linux syscalls / Winsock2), `std/net/http`, `std/crypto/tls`, `std/task`, `pleb test`. Linux-only `epoll` and Unix sockets return unsupported errors on Windows. |
| `v0.9.x` (pre-`v1.0`) | `macos-aarch64`, `macos-x86_64`, deterministic `--vm` | Promoting macOS Mach-O64 targets to Tier 1 native CI before `v1.0`, plus further deterministic IR VM (`--vm`) optimizations so deterministic execution, `check law`, and loop `invariant` enforcement layer cleanly on top of Lean-replayed `law`s. |
| `v1.0` (planned) | `linux-aarch64`, unboxed containers | Promoting `linux-aarch64` (cross-emitter in-tree today) to Tier 1 native CI, unboxed numeric/struct containers, and `v1.0` language/stdlib stability. |

## Standard library and tooling

The compiler bundles 59 `std/*` modules with 328 Lean-replayed laws covering I/O, OS descriptors and environment, TCP/UDP/poll sockets (plus Linux `epoll`), HTTP/1.1, TLS 1.3, SHA-256/512, HMAC/HKDF, AES-GCM, ChaCha20-Poly1305, X25519/Ed25519, P-256, PEM keys, JSON/CSV/TOML/binary/hex/base64, DEFLATE/zlib/gzip, tar/zip, Thompson NFA `regexp`, HTML/templates, cooperative `std/task`, `std/sync`, `std/testing`, PNG, and `window` (X11, Win32, headless).

Module management uses `pleb.toml` v2, `pleb.sum` (`h1:` tree hashes and `laws:` attestations), Minimal Version Selection, `pleb init`, `pleb get`, `pleb mod {tidy,verify,vendor,graph,why}`, offline `vendor/`, and `tools/pleb-proxy/`.

For editors and automation, the compiler includes `pleb lsp` over stdio, `--format json` on `pleb check`, `pleb test`, and `pleb doc`, and generated reference pages including [`/llms.txt`](https://pleblang.org/llms.txt).

## Trust boundary

- Formally proved in Lean `4.34.0` (and checked in Bend): the `S1` ownership and borrow checker and `NativeStorage` seam (`77/77` Lean theorems within `[propext, Classical.choice, Quot.sound]`, `7/7` Bend checks), plus independent replay of emitted `S2` law certificates.
- Tested rather than formally proved: parsing, type checking, IR lowering, optimization, and native code emission. These are covered by `checked_storage = 1` builds, a 1,200-case differential ownership oracle, conformance and error matrices, fuzzing, and byte-identical `Stage 2 == Stage 3` self-hosting.
- Details are in [hardening/AUDIT.md](hardening/AUDIT.md).

## Examples

- [`examples/web-server/`](examples/web-server/main.pleb): Linux `epoll` HTTP/1.1, JSON, SSE, and gzip server with a `FROM scratch` [`Dockerfile`](examples/web-server/Dockerfile).
- [`examples/2d-game/`](examples/2d-game/main.pleb): 2D arena game in a Linux X11 or Windows window, or `--headless` RGBA PNG output.
- [`pleblang/pleb-examples`](https://github.com/pleblang/pleb-examples): standalone example tracks including Lean certificate replay.

## Docs and related repos

- Guides: [guide/QUICKSTART.md](guide/QUICKSTART.md), [guide/GUIDE.md](guide/GUIDE.md), [guide/STD.md](guide/STD.md), [guide/LAWS.md](guide/LAWS.md), [guide/PROOFS.md](guide/PROOFS.md), [guide/ERRORS.md](guide/ERRORS.md), [guide/FMT.md](guide/FMT.md)
- Specification: [SPEC.md](SPEC.md), [GRAMMAR.md](GRAMMAR.md), [docs/RELEASE.md](docs/RELEASE.md), [docs/BENCHMARKS.md](docs/BENCHMARKS.md), [hardening/AUDIT.md](hardening/AUDIT.md)
- Tooling: [`tree-sitter-pleb`](https://github.com/pleblang/tree-sitter-pleb), [`pleb-vscode`](https://github.com/pleblang/pleb-vscode), [`pleb-mcp`](https://github.com/pleblang/pleb-mcp)
- Contributing & security: [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [GitHub Discussions](https://github.com/pleblang/pleb/discussions)

## License

MIT. See [LICENSE](LICENSE).
