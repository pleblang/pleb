# Quickstart

This guide installs Pleb, creates a project, proves a `law`, and builds a native executable. You can also try the language at [play.pleblang.org](https://play.pleblang.org).

## 1. Install

Linux and macOS:

```sh
curl -fsSL https://pleblang.org/install.sh | sh
```

Windows (PowerShell):

```powershell
irm https://pleblang.org/install.ps1 | iex
```

Verify the binary:

```sh
pleb --version
```

Both installers verify `SHA256SUMS` before placing the executable. Release archives are on [GitHub Releases](https://github.com/pleblang/pleb/releases). `v0.9` supports `linux-x86_64` and `windows-x86_64`; macOS Tier 1 support and deterministic `--vm` optimizations are landing in `v0.9.x` ahead of `v1.0` (`linux-aarch64` Tier 1 and unboxed containers).

## 2. Create a project

```sh
pleb init hello-pleb
cd hello-pleb
```

Pass `--ai` (and optionally `--claude`) to also write `AGENTS.md` / `CLAUDE.md` pointing tools at `/llm/lang-brief.md`.

## 3. Write a function, a law, and a test

Replace `main.pleb` with:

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
    if clamp_nonneg(12) != 12 { return error("expected 12") }
    return noerr
}

func main() err {
    return io::print("clamp(-5)=" + clamp_nonneg(-5).to_str())
}
```

Run checks, tests, and build:

```sh
pleb test main.pleb
# PROVED  clamp_nonneg_ge_zero
# PASS    test_clamp
# 1 laws proved, 1 passed, 0 failed

pleb run main.pleb
# clamp(-5)=0

pleb build -O2 main.pleb -o hello
./hello
```

## 4. Handle errors

Recoverable failures return `(value, err)` or `err`, and callers must check or return `err` in the same block (`E005`). Integer and byte division require a nonzero literal or a zero-checked variable (`E014`). Out-of-bounds list and slice accesses abort.

```pleb
import std/io

func safe_div(a: int, b: int) (int, err) {
    if b == 0 { return 0, error("division by zero") }
    return a / b, noerr
}

func main() err {
    q, e := safe_div(42, 6)
    if e != noerr { return e }
    return io::print("42 / 6 = " + q.to_str())
}
```

## 5. Formatting, JSON output, and editor support

```sh
pleb fmt main.pleb
pleb check --lint main.pleb
pleb check --format json main.pleb
pleb test --format json main.pleb
pleb doc --format json main.pleb
```

The compiler also provides `pleb lsp` over stdio. Editor and tool packages live in [`pleblang/pleb-vscode`](https://github.com/pleblang/pleb-vscode), [`pleblang/tree-sitter-pleb`](https://github.com/pleblang/tree-sitter-pleb), and [`pleblang/pleb-mcp`](https://github.com/pleblang/pleb-mcp).

## Next

- [Language Guide](GUIDE.md)
- [Laws Guide](LAWS.md)
- [Proofs (advanced)](PROOFS.md)
- [Standard Library Reference](STD.md) (59 modules, 328 Lean-replayed laws at `/pkg/`)
- [Runnable examples](https://github.com/pleblang/pleb-examples)
- [LLM brief](/llm/lang-brief.md)
