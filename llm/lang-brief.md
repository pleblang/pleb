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
