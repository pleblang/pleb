# Specification: the laws of the law

This document states the invariants the compiler itself must satisfy. They are the highest-priority requirements in the project. A compiler that compiles a program violating any of these is broken, regardless of whether the bug is found by a user or by the test suite.

## S1 — Soundness (ownership)

For every program `P` the compiler accepts:

> There is no execution of `P` that reads a value after its owner has moved it, writes through a shared borrow, or observes two live `&mut` borrows of the same value.

This is a theorem about the compiler, not about the program. It is established by:
1. A model of the borrow checker as a relation over program states.
2. A proof that the accepted program's execution relation is a subset of the safe-execution relation, established twice: once in **Lean 4** (an external, independently-audited theorem prover) and once in **Bend** (a language whose own proof checker is the closest published relative of this design). Both proofs are committed to the repository and re-run in CI on every compiler change.

A counterexample is a P0 bug and halts the release.

## S2 — Soundness (proofs)

For every law `L` and proof `Π` the checker accepts:

> `L` is valid in the semantics of the language. I.e., every closed instance of `L` holds under the standard interpretation of the defined functions.

The proof checker is restricted to the **loop-free fragment**: proofs and the functions they reason about are straight-line terms built from defined equations, `match`, and structural induction over `int`, `list`, and `choice`. No `for` may appear in a lawed function (E209), and `float`/`map` are rejected (E208). This restriction is what makes the fragment decidable and what the meta-proofs (S1) verify.

### Two-Tier Verification Boundary (`v0.9.2-rc`)

Pleb separates compile-time proofs from runtime/VM enforcement strictly:

- **Tier 1 (`law` -> `PROVED`)**: Loop-free, pure compile-time proofs replayed by **Lean `4.34.0`**. `PROVED` and `pleb check --certificates` are reserved exclusively for Tier 1.
- **Tier 2 (`check law` & `for`-loop `invariant { ... }` -> `ENFORCED`)**: Executed deterministically on the IR VM (`pleb run --vm`, `pleb build --vm`, `pleb test --vm`). Supports `for` loops, IEEE-754 `float` (canonical quiet NaN `0x7ff8000000000000`, no FMA contraction), and insertion-ordered `map`s. Tier 2 checks report `ENFORCED (vm, <N> runs, seed=<S>)` or a reproducible counterexample + trace and are **never** labeled `PROVED`.

Soundness follows if:
1. The reducer is strongly normalizing (termination, S3) and confluent (normal form unique).
2. Structural induction rules are admissible over the inductive definitions of `int`, `list`, `choice`.
3. The only axioms are the defined functions' own equations.
4. The Lean 4 and Bend meta-proofs of the checker's reduction rules hold, independently of the self-hosted implementation.

## S3 — Decidability

Type checking, ownership checking, and proof checking all terminate on all inputs, valid or invalid.

- Type checking: the inference relation is finitely branching and the search space is bounded by the program's size. (Proved by construction: bidirectional typing with no backtracking beyond a bounded disambiguation step.)
- Ownership checking: region analysis is a dataflow problem over a finite lattice; it terminates by monotone convergence.
- Proof checking: the reducer is strongly normalizing (S2.1). The case-analysis and induction rules are applied only to structurally smaller terms, so the proof search is well-founded.

If any of these is found to be undecidable in practice (a proof that loops), that is a P0 bug. The fallback is to reject with E203, not to accept.

## S4 — The error channel is total

There is exactly one mechanism for signalling failure in the language: the `err` element of a return pair.

- There is no `panic`, no `exception`, no `abort`, no `exit` in ordinary code (only `main`'s return drives the process exit code).
- Every function whose declared return includes `err` must supply `err` on every path (E003/E006).
- Every call to such a function must use the returned `err` in the same block (E005).
- Executable integer and byte division and remainder require a statically established nonzero divisor (E014). Code can handle a zero divisor explicitly and return `err` where appropriate. Floating-point arithmetic follows IEEE 754.
- The runtime's own failures (allocation, I/O, system-call) are surfaced as `err` to the caller of the `std` function; they are never silent and never fatal outside `main`.

A program that can fail cannot fail silently.

## S5 — Determinism

- `pleb fmt` is a pure function of its input text. Same input, same output, every time, on every machine.
- `pleb check` on the same input with the same compiler version produces the same diagnostics, in the same order.
- Program execution is deterministic given the same inputs and the same OS-scheduling-irrelevant structure. (Thread scheduling is not controlled; the language forbids data races, so observation order of *shared* state is a non-issue because there is no shared state. Channel receive order is the channel's order.)
- Under the **Deterministic IR VM (`--vm`)**, execution is bit-exact across platforms: canonical quiet NaN (`0x7ff8000000000000`) normalization after every float arithmetic op, no FMA contraction, deterministic virtual monotonic clock (`time::monotonic_ns`), `--seed <N>` PRNG and hash seeding, insertion-ordered `map` iteration, cooperative deterministic fiber scheduling, and bounded `--fuel <N>` instruction execution (trapping fail-closed with a call/step trace on exhaustion).

## S6 — No hidden state

- There are no writable globals. `const` is the only top-level name and it is immutable.
- There is no implicit I/O. A function that reads stdin or writes stdout is one that calls a `std/io` function, visibly.
- The runtime does not mutate user data. The only shared, mutable, runtime-managed allocation is the `str` intern table and channel buffers, both of which are accessed only through their APIs, which preserve the ownership invariants (S1).

## S7 — One canonical form

For every well-formed program `P`, there exists exactly one program `Q` such that `pleb fmt(Q) == Q` and `Q` is semantics-equivalent to `P`. The set of fixed points of `pleb fmt` is the set of canonical programs, and semantics-equivalence classes intersect it in exactly one point.

This makes diffs, reviews, and searches total. It is a user-visible guarantee and is tested on every formatter change.

## S8 — The standard library is checked

Every law declared in `std` is checked by the compiler in every build. A release cannot ship with an unchecked or failed law in the standard library. `pleb check` on `std` is part of the release gate.

## Violation policy

A violation of S1–S8 is:
1. A P0 bug.
2. Tracked with a reproduction, a root-cause, and a fix.
3. Fixed before the next release, no exceptions.
4. Added to the test suite as a regression test that fails if the bug returns.

These eight are the contract. The language can add features, change performance, and evolve its syntax (with a major version bump). It cannot break S1–S8.
