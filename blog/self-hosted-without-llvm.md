---
title: Building a self-hosted compiler without LLVM (and what broke on Windows)
date: 2027-01-02
summary: Notes on shipping Pleb v0.9: what the language looks like, skipping LLVM, an 8-byte Win64 stack-alignment bug, compile-time laws replayed in Lean 4, and honest benchmarks.
---

Pleb is a small, statically typed compiled language we've been building. It compiles straight to standalone Linux and Windows executables with no LLVM, no C compiler, and no external linker.

You can mess around with it in the browser at [play.pleblang.org](https://play.pleblang.org) or browse the code on [GitHub](https://github.com/pleblang/pleb).

## What the language looks like

Pleb makes a few blunt cuts to stay small:

- Values move by default, with scoped `&` and `&mut` borrows over copy-on-write refcounting. You can't put references in structs or return them, so there are no garbage-collector pauses, no Rust-style lifetime annotations, and no `unsafe`.
- Errors are `(value, err)` tuples you have to check in the same block. No exceptions, though out-of-bounds slices still abort.
- No recursion, no macros, no user generics (just built-in `list<T>`, `map<K, V>`, `opt<T>`, `channel<T>`, `handle<T>`).
- One formatter (`pleb fmt`).

For pure, loop-free functions you can also write `law` blocks next to normal unit tests:

```pleb
law sort_is_idempotent(xs: list<int>) {
    xs.sorted_ints().sorted_ints() == xs.sorted_ints()
}

func max_int(a: int, b: int) int {
    if a >= b { return a }
    return b
}

law max_int_commutes(a: int, b: int) {
    max_int(a, b) == max_int(b, a)
}
```

`pleb test` checks those across all inputs at compile time (not just random samples) and can export proof certificates replayed from scratch in Lean 4 (326 proved laws across the stdlib). Worth being clear about where that stops: Pleb isn't a formally verified compiler end-to-end. The parser, type checker, IR lowering, optimizer, and machine-code emitters are tested rather than proved, and laws only cover pure, loop-free code without maps.

## Why skip LLVM

Mostly for fast feedback and zero toolchain baggage. The compiler is written in Pleb itself and emits native ELF64 (Linux) and PE32+ (Windows) binaries directly:

- Warm `-O2` builds take 16–49 ms on a Ryzen 7 3700X, and static Linux binaries come out around 300–680 KB and under 1.2 MiB RSS.
- The compiler rebuilds itself in about 43 seconds, and every CI run compiles it twice from scratch to check that both outputs come out byte-for-byte identical.

The catch is you own every ABI bug yourself. When getting Winsock2 working on Windows, single-threaded sockets passed fine, then multi-threaded echo servers started failing with `WSAEFAULT (10014)` ("invalid buffer address") inside `recv()`. The buffer was fine. One `sub rsp, 32` instead of `sub rsp, 24` in the thread entry stub left spawned threads 8-byte misaligned, an aligned `movaps` inside `mswsock.dll` faulted, and Windows caught it in its exception handler and handed back `WSAEFAULT`. Changing `32` to `24` fixed the whole Windows networking suite.

## Benchmarks (the good and the bad)

On short scalar and byte-buffer loops (`squares`, `nbody`, `sha256`), Pleb `-O2` matches C, Rust, and Go because static binaries don't pay dynamic linker startup.

On allocation-heavy stuff it's still slow: `json_roundtrip` takes `85.6 ms` vs Go's `6.2 ms`, and `map_churn` takes `14.3 ms` vs `4.6 ms`. Right now non-byte lists, maps, and enums use uniform 16-byte boxed cells with copy-on-write refcounting. Unboxed containers are on the list for `v1.0`. Full numbers are on [Benchmarks](/docs/benchmarks/).

## Where it's at

- [play.pleblang.org](https://play.pleblang.org) is a 2.6 MB static Pleb HTTP server running user jobs inside sandboxed containers (`nsjail` + seccomp).
- `v0.9` treats Linux and Windows x86-64 as Tier 1. macOS Tier 1 support and further deterministic IR VM (`--vm`) optimizations (bringing deterministic execution on top of laws) are landing in `v0.9.x` before `v1.0`; `linux-aarch64` Tier 1 and unboxed containers are planned for `v1.0`.
- The pure-Pleb crypto stack (Ed25519, X25519, ChaCha20, AES-GCM, SHA-256, TLS 1.3) passes RFC vectors and OpenSSL tests, but hasn't been externally audited.

If you want to try it locally: `curl -fsSL https://pleblang.org/install.sh | sh` (or `irm https://pleblang.org/install.ps1 | iex` on Windows).
