# Soundness Audit & Verification Guide

This guide documents the formal verification perimeter of the self-hosted Pleb compiler: what is claimed, what proves each claim, what is trusted, and where the formal proofs stop. The gaps listed in [Where the proofs stop](#where-the-proofs-stop) are the primary places for independent reviewers to inspect.

## Current `v0.9` Verification Summary

Originally written at the `r10-audit-1` milestone and updated through `R11` and `v0.9`:

- **Lean `4.34.0` + Bend compiler soundness theorems:** **77/77** Lean theorems verified mechanically to depend strictly on `[propext, Classical.choice, Quot.sound]` ([check-proofs.sh](check-proofs.sh)), plus **7/7** Bend dual checks.
- **Lean `4.34.0` law certificate replay:** **387/387** accepted laws across **81** certificates replayed from scratch by [KernelCheck.lean](proofs/KernelCheck.lean) (`50` invalid proofs rejected with zero certificate; **3/3** broken-kernel mutations caught by [test-broken-kernel.py](test-broken-kernel.py)).
- **Anti-drift & differential gates:** **99/99** cited compiler spans SHA-256 locked ([check-citations.py](check-citations.py)), **55/55** bounded worklist loops audited ([check-s3-budgets.py](check-s3-budgets.py)), and **1,200/1,200** generated CFG programs cross-checked against [VerifyOwnershipOracle.lean](proofs/VerifyOwnershipOracle.lean) (`0` soundness bugs, `0` precision diffs).

## What is claimed

[SPEC.md](../SPEC.md) states three properties. The gate asks for S1 and S2, plus S3 for the checks they rely on.

- **S1 (ownership).** No execution of an accepted program reads a moved value, writes through a shared borrow, or observes two live `&mut` borrows of one value.
- **S2 (proofs).** Every law the checker accepts is valid: it holds for every closed instance, under the defined functions' meaning.
- **S3 (decidability).** Checking terminates on every input. A check that can't finish rejects with E203 and never accepts.

Scope: the self-hosted compiler in `compiler/`, building with the per-function native backend (`compiler/emit.pleb` for x86-64, `compiler/emit_a64.pleb` for AArch64; ELF64, PE32+, and Mach-O64 containers). The historical Stage 0 bootstrap seed (`b3a81b32`, retired in Phase 6) is out of scope; the compiler now bootstraps strictly self-hosted (`Stage 2 == Stage 3` byte-identical) in public CI.

## How each claim is argued

### S1: two halves

**Checker half: the accepted dataflow implies safe paths.** These are proved in Lean, and each definition cites the lines of `compiler/ownership.pleb` it models.

| Link | Theorem | File |
|---|---|---|
| Every run of the lowered program, cut off at any point, follows a walk through the operation graph from its entry. | `lowered_runs_walk` | [OwnershipLowering.lean](proofs/OwnershipLowering.lean) |
| If `analyze`'s worklists drain with no error, the tables are a fixed point of the analysis. | `analyze_sound` | [OwnershipWorklist.lean](proofs/OwnershipWorklist.lean) |
| At such a fixed point, every path passes every S1 check against its own exact state. | `accepted_paths_safe`, from `step_sound` | [OwnershipFlow.lean](proofs/OwnershipFlow.lean) |
| A loan derived through a reference names the place the reference reaches, or a 16-selector prefix of it, and conflicts with the real place are seen. | `derive_names`, `names_overlaps` | [OwnershipFlow.lean](proofs/OwnershipFlow.lean) |

Bend ([ownership-flow.bend](proofs/ownership-flow.bend)) restates the core of `step_sound` independently: each check is monotone in the state, joins keep one mutability, and `pair.0` and `pair.00` conflict.

**Storage half: native storage behaves as values.** [NativeStorage.lean](proofs/NativeStorage.lean) models cells, counted heap objects and the IR operations. It proves that reference counts stay exact, and that each operation changes exactly the cells the source program says (`store_sound`, `move_sound`, `push_sound`, `pop_sound`, `alloc_sound`, `drain_sound`, `drain_exists`). `write_sound` proves the same for writes through a place after `unique()`. [README.md](README.md#storage-refinement) states the correspondence and the assumptions this half takes from the checker.

**Run-time evidence.** The checking build (`checked_storage` in `compiler/ir.pleb` and `compiler/emit.pleb`) asserts the storage invariant on every retain, release and write through a place. [check-storage.sh](check-storage.sh) builds it, rebuilds it byte for byte, and runs conformance and the native suite with it.

### S2: certificates replayed in Lean

1. [KernelRules.lean](proofs/KernelRules.lean) gives a big-step semantics of the loop-free fragment (`Ev`, `Run`) and defines validity (`ValidLaw`). Each rule of `compiler/proofs.pleb` gets a soundness theorem, and `law_valid` turns a closed proof into validity. The header lists where the model and the kernel differ.
2. `pleb check --certificates` prints, for a module whose laws all pass, the module as the kernel read it. It prints nothing for a rejected module.
3. [KernelCheck.lean](proofs/KernelCheck.lean) reads each certificate and checks every law again from its source and proof. `red_sound` covers reduction, `chk_sound` covers proof scripts, and `checkLaws_sound` proves that every law it accepts is a `ValidLaw` of the program.
4. In CI, [emit-certificates.py](emit-certificates.py) emits a certificate for every accepted law across the standard library (`317` laws across `56` modules), compiler/package-manager invariants (`mvs_laws.pleb`), flagship apps, conformance proof modules, and native fixtures: **387 laws in 81 modules** (up from 33 laws in 23 modules at `r10-audit-1`). It also checks that the 50 invalid proofs are rejected with no certificate. [replay-certificates.sh](replay-certificates.sh) replays every certificate in Lean 4.34.0 and checks that both the replayed count and sorted law names match.

So for a certified law, S2 rests on KernelRules' semantics and on the reading in `build`, not on `compiler/proofs.pleb`. A kernel bug that accepts a false law in a checked module fails the replay; [test-broken-kernel.py](test-broken-kernel.py) verifies this continuously against three injected kernel mutations (`int-lt-as-le`, `case-binder-shadows-const`, `close-check-accepts-false`).

S2.1 (unique normal forms) is proved for the kernel itself: `intern_spec` and `ids_faithful` show that its terms are canonical, and `rep_unique` and `proves_unique` show that any two derivations for one expression agree in meaning.

### S3: caps that reject

Every capped loop in `ownership.pleb`, `control.pleb` and `proofs.pleb` reports E203 when its cap ends with work left. `run_ok_drained` proves that such a loop accepts only after draining. `ticking_never_capped` and `kernel_ticking_loops` prove that the kernel's loops, which spend fuel on every iteration, stop before their caps.

## What is trusted

- **Lean 4.34.0 and its kernel.** Every Lean file sets `warningAsError`, so a `sorry` fails the check. The main theorems are followed by `#print axioms`, which lists only a subset of `propext`, `Classical.choice` and `Quot.sound`. Both `replay-certificates.sh` and [check-proofs.sh](check-proofs.sh) mechanically assert every `#print axioms` output uses only those axioms (**77 theorems** verified across all 16 Lean proof files in `v0.9`).
- **Bend**, pinned at `6180be5b`, for the restated checks. It runs on Bun 1.3.3 and checks its proofs with Lean.
- **The models' fidelity to the code.** A theorem is only as good as its model's match with the Pleb source. The models cite the lines they follow, but nothing checks the match mechanically. **This is the main thing to audit.**
- **`build` in KernelCheck.lean**, which reads a certificate into the Lean syntax. Where it is unsure, it fails rather than guessing, and a failed reading rejects the law. A wrong reading could still make Lean check a different law from the one the source states.
- **The certificate printer** (the Certificates section of `compiler/proofs.pleb`) and the counting in `emit-certificates.py` and `replay-certificates.sh`. If a law were left out of its certificate and the counts still matched, that law would go unchecked.
- **The routines of s2n-bignum and what calls them.** On Linux x86-64 the arithmetic of X25519, Ed25519, P-256, P-384 and RSA in `std/crypto` is machine code from AWS's [s2n-bignum](https://github.com/awslabs/s2n-bignum), carried in `compiler/s2n_bignum.pleb`. A program holds only the routines that it can call. Other targets run plain Pleb.
  - *Proved, in HOL Light and not in Lean:* what each of the 20 routines computes, for its exact bytes. [check-s2n-bignum.py](check-s2n-bignum.py) checks in CI that the bytes embedded here, those that the assembler makes and those in the proofs are the same. [replay-s2n-proofs.sh](replay-s2n-proofs.sh) checks the proofs themselves, which takes under two hours on 12 cores and is not part of CI.
  - *Proved as well for 15 of them:* the order of instructions and memory accesses does not depend on the numbers, and no access leaves the memory that the routine is given. The other five are written to that rule but have no such proof: the multiplication modulo p of P-256, which has no branches, and `mod_invert`, `mod_power`, `mont_mul` and `mont_square`. Of these, `mod_power` works with private RSA exponents. `mod_invert` has a part in signing with P-256, but never sees the secret nonce: `inverse_of_secret` in `std/crypto/p256.pleb` multiplies it by another secret number first, and takes that out of the answer. The multiplication modulo p of P-256 sees secret numbers too, when `std/crypto/p256.pleb` signs, makes a public key or agrees on a key: that its time does not depend on them rests on its having no branches and no table. The others work with public numbers only.
  - *Trusted:* HOL Light, and s2n-bignum's model of the processor.
  - *Tested, not proved:* the calls in `compiler/emit.pleb`, the functions under "Routines of s2n-bignum" in `compiler/runtime/core_common.pleb`, and the code in `std/crypto` that puts the routines together. The proofs of adding points leave out adding a point to itself. `same_point` in `std/crypto/ecdsa.pleb` finds that case, and `check-stdlib.py` tests it.
- **The seed and the bootstrap chain.** Stage 1 is built by the pinned Rust seed, and Stage 2 by Stage 1. A seed that miscompiled Stage 1 in a way that reproduces itself is outside these proofs. The ladder in `check-storage.sh` (a byte-for-byte rebuild) is the only check on this.

## Where the proofs stop

These are known and are the priority for review.

**S1**
1. **Checker-to-storage seam (`S1Composition.lean`) vs. unmodelled lowering:** In `R11`/`v0.9`, [S1Composition.lean](proofs/S1Composition.lean) formally joins `OwnershipLowering.lowered_runs_walk`, `OwnershipWorklist.analyze_sound`, `ChannelSafety.channel_paths_safe`, and `NativeStorage` (`s1_end_to_end_sound`, plus `packed_list_no_ref` for packed `list<byte>`). However, the concrete lowering in `compiler/ir.pleb` from AST to IR and machine emission in `compiler/emit.pleb` / `compiler/emit_a64.pleb` remain audited by tests, differential oracle, and `checked_storage = 1` rather than Lean proofs.
2. **The IR and x86 emission are not modelled.** NativeStorage models the IR operations. The lowering in `compiler/ir.pleb` from source to IR, and `compiler/emit.pleb` from IR to x86-64, are evidenced by tests and the checking build, not proofs.
3. **The type checker is not modelled.** The ownership proofs rely on type distinctions (for example, `&T` and `&mut T` differ, E001). KernelRules leaves type checks out because they only reject, but it assumes the goal is well typed.
4. **Channel operations are `nop`** in OwnershipLowering.
5. **Storage assumptions:** no program code runs between the steps of a walk, a `&mut` cell never outlives its frame, and bignums and string constants are static. The first is a property of the `place` action in `compiler/ir.pleb`, and the second follows from the checker.
6. **Bend restates part of the argument.** SPEC.md asks for the S1 proof in both Lean and Bend. Bend restates the core step (monotone checks, mutability at joins, selector overlap), not joins, liveness or the path induction.

**S2**
7. **Certificate coverage.** CI certifies and replays **387 laws in 81 modules** across `std/*`, MVS laws, flagship examples, conformance suites, and native fixtures (plus 50 invalid proofs rejected with no certificate and 3 broken-kernel mutations caught). Arbitrary user laws are replayed when run with `pleb check --certificates` and `replay-certificates.sh`.
8. **The model's differences from the kernel**, listed in KernelRules.lean's header. Each is argued there and remains unchanged.

**S3**
9. **Type checking termination isn't proved.** SPEC.md argues it informally. In `compiler/defaults.pleb`, `plan()` now checks `tasks.len() == 0` on loop exit so exhausting its 524,288-step budget can never accept a partial default subtree.

**Implementation issues — status at audit close**
10. The in-tree Rust checker in `src/` is retired in Phase 6 (Rust-free cutover); `compiler/` rejects `selector-alias` (`E031`).
11. **Closed:** The `check` cache is now keyed by the compiler executable's own content hash (`raw::compiler_hash()` -> `executable_hash()` in `compiler/runtime/os_linux.pleb`) in addition to source inputs and `cache_version`.
12. Bignums are never freed (known memory limit; Stage 1 building Stage 2 and `check-storage.sh` remain bounded by CI swap).

## Audit completion (Phase 5, `R10-arm64`)

Citation-by-citation audit completed against the self-hosted compiler for both `linux-aarch64` and `linux-x86_64`:
- `compiler/ownership.pleb` and `compiler/control.pleb` match base commit `2a7d608` identically; all line citations in `OwnershipFlow.lean`, `OwnershipWorklist.lean`, `OwnershipLowering.lean`, and `ownership-flow.bend` remain exact.
- `compiler/proofs.pleb` differs from `2a7d608` only in `preflight` (3 lines handling multi-statement anonymous function bodies).
- `tag_float` (4) and `tag_fn` (15) are uncounted immediates in `counted()`, `rt.retain`, and `rt.release` on both `emit.pleb` and `emit_a64.pleb`. `tag_channel` (16) and `tag_thread` (17) are atomic refcounted heap objects (`lock xadd` on x86-64, `ldaxr`/`stlxr` on AArch64) released via `drop_sync`, with `contains_reference` preventing `tag_ref` from crossing channel or thread boundaries. `sort_list` sorts into a fresh `rc == 1` list and preserves the receiver on comparator error. `compiler/ir.pleb` rolls back `ctx.walks` and `ctx.synth` after its trial `place` probe.
- `hardening/check-proofs.sh` passed with Lean 4.34.0, Bun 1.3.3, and Bend `6180be5b`: 63 theorems mechanically verified against `{propext, Classical.choice, Quot.sound}` and all 7 Bend models reporting `ALL PROOFS CHECK`.
- `hardening/emit-certificates.py` + `hardening/replay-certificates.sh`: 33 laws in 23 modules certified identically on `linux-aarch64` and `linux-x86_64`, all 33 replayed cleanly in Lean 4.34.0, and 50 invalid proofs rejected without a certificate.
- `hardening/check-storage.sh`: passed byte-identically on `linux-aarch64` (`31bd08b9260a423c478af6206903675594c100adf9593ab088ac8bfc514a54c6`) and `linux-x86_64` (`a1285d65b80a51f7f2b2867c0726b2eb7e562f80161847c7af30fd433f607138`, temp copy skipping only Rosetta `ulimit -v 16384`) with full conformance (incl. 310 batched native corpus units, threads, channels, floats, fn values) and `check-native.sh`.

## R11 hardening update (Track 1)

Closed gaps and added mechanical verification gates on branch `r11`:
- **Unified S1 end-to-end seam (`hardening/proofs/S1Composition.lean`):** Joins `OwnershipLowering.lowered_runs_walk`, `OwnershipWorklist.analyze_sound`, `ChannelSafety.channel_paths_safe`, and `NativeStorage.write_sound` / `no_ref_across_boundary` via `Refines` (`s1_no_dangling_ref`, `s1_safe_write_sound`, `s1_end_to_end_sound`).
- **Closed-channel must-analysis (`hardening/proofs/ChannelSafety.lean`):** Models E037 intersection joins (`ownership.pleb:1195-1197, 1281-1285, 1455-1469`), proving `cErr_mono`, `channel_must_closed_exact`, and `channel_paths_safe`.
- **Phase 2–4 runtime primitives (`hardening/proofs/NativeStorage.lean`):** Adds `Tag` classification (`float_fn_uncounted`, `sync_is_counted`), `containsRef`/`NoRefWithin` (`no_ref_across_boundary`), `channel_send_sound` (including self-send `rc` bump), `channel_recv_sound`, `thread_spawn_sound`, and `drop_sync_sound`.
- **Mechanical anti-drift citation lock (`hardening/check-citations.py` + `hardening/citations.lock.json`):** Realigned all shifted `ownership.pleb` citations across `OwnershipFlow.lean`, `OwnershipWorklist.lean`, and `ownership-flow.bend`, locking 99 cited source spans by enclosing function name and SHA-256 hash.
- **Parallelized proof gate (`hardening/check-proofs.sh`):** 4-tier Lean DAG + parallel Bend runs (`PLEB_PROOF_JOBS=6`).
- **Differential ownership oracle (`hardening/proofs/VerifyOwnershipOracle.lean` + `hardening/check-ownership-oracle.py`):** 1,200 generated multi-category CFG programs cross-checked against `pleb check` (`agreed_ok=668`, `agreed_err=532`, `precision_diffs=0`, `soundness_bugs=0`).
- **Certificate name cross-check & broken-kernel gate (`hardening/emit-certificates.py`, `hardening/replay-certificates.sh`, `hardening/test-broken-kernel.py`):** Verifies sorted law-name equality alongside counts and proves mutated `proofs.pleb` rules (`int-lt-as-le`, `case-binder-shadows-const`, `close-check-accepts-false`) are rejected by Lean replay.
- **Mechanical S3 loop-budget audit (`hardening/check-s3-budgets.py`):** Audits 47 bounded loops across 8 compiler files.

### `compiler/runtime/core_common.pleb` + `os_linux.pleb` `raw::fault` classification (Track 9B)

| Category | Sites (pre-split `core.pleb` lines) | Justification |
|---|---|---|
| Checked arithmetic trap | `440` (`integer division by zero`) | Defense-in-depth behind static E014 nonzero-divisor proof |
| Unchecked indexing / slicing traps (contractual) | `696, 699, 1040, 1049, 1056, 1244, 1246, 1249, 1254` | Intentional bounds/UTF-8 traps for `xs[i]`, `m[k]`, `.slice(a, b)`; fallible callers use `.get()` |
| Dynamic `checked_storage = 1` assertions | `1068, 1070, 1078` | Compiled only in storage-checking build to assert RC=1 and no-path-aliasing invariants |
| Unreachable-after-typecheck traps | `698, 715, 1092, 1097, 1100, 1109, 1114, 1122, 1132, 1149, 1164, 1264, 1294, 1521, 1545, 1940, 3115, 3120, 3439, 3450, 3784, 3792, 3793, 3939, 4006, 4016, 4023, 4038, 4046, 4075, 4133, 4152` | Type checker forbids reaching these tag mismatches in accepted programs |
| Thread-boundary reference guard | `4079` (`a borrow cannot cross a thread boundary`) | Defense-in-depth behind S1 E033/E034 and `contains_reference` |

All recoverable OS errors (file I/O, `rename`, dirs, sockets, process spawn/wait, UTF-8, `to_int`) propagate through the total `err` channel (`noerr` / `os_error(result)`).

## Reproducing

Everything runs on Linux x86-64 (Ubuntu 24.04; WSL works) with about 16 GB of memory plus swap.

- **Proofs:** install Lean 4.34.0 and Bun 1.3.3, check out Bend at `6180be5b`, then run `hardening/check-proofs.sh PATH_TO_BEND`. It takes a few minutes.
- **Compiler:** build the seed at `b3a81b32` with Rust 1.90.0, then Stage 1 and Stage 2 as in the `linux-self-host` job of [hardening.yml](../.github/workflows/hardening.yml). That takes about 10 minutes.
- **Suites:**
  - `python3 compiler/check-conformance.py STAGE2`
  - `compiler/check-native.sh STAGE2 linux-x86_64`
  - `hardening/check-storage.sh STAGE2`
- **Certificates:** `python3 hardening/emit-certificates.py STAGE2 OUT`, then `hardening/replay-certificates.sh OUT`. To check a law of your own, run `pleb check --certificates FILE > OUT/name.cert` and replay it.

## Suggested order

1. Read SPEC.md S1–S3 and the README's Linux section.
2. **S2:** KernelRules' semantics and `ValidLaw`. Ask whether the semantics matches what compiled Pleb programs compute: integer division, short-circuiting, `filter`, `sort_ints`, string equality. Then `build` in KernelCheck.lean against the certificate printer. Writing a false law that Stage 2 accepts is the most direct test. If the replay doesn't reject it, that's a finding.
3. **S1 checker:** OwnershipFlow and OwnershipLowering against `compiler/ownership.pleb`, citation by citation. Programs that pass `check` yet move, alias or write through a shared borrow at run time are findings.
4. **S1 storage:** NativeStorage against `compiler/runtime/core_common.pleb`, `ir.pleb` and `emit.pleb`, then gap 1 above.
5. **S3:** look for any loop or recursion in the checker that can end without draining and still accept.

## Reporting findings

Report each finding with the revision, a file and line, and a program or input that shows it where possible. Each finding is fixed on a later commit with a regression test. It goes into the findings table in [README.md](README.md#independent-audit) with its fix and test, and the audit closes when every finding there is fixed or agreed with the reviewer to be out of scope.
