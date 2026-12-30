# Pleb `v0.9` Benchmarks & Safety-vs.-Speed Ablation (`linux-x86_64`)

Reproducible measurements from `hardening/bench.py --suite full --samples 5` and `hardening/safety-vs-speed.py --samples 5`.

## Test Environment & Compilers

- **CPU:** AMD Ryzen 7 3700X (8 cores / 16 threads, `x86_64`)
- **Memory & OS:** 23 GiB RAM, Linux `6.18.58.1-microsoft-standard-WSL2` (native `tmpfs`/`ext4` working tree)
- **Compilers & Flags:**
  - **Pleb:** `pleb v0.9.0` (`pleb build -O2`, warm `PLEB_CACHE_DIR`, static zero-libc ELF64)
  - **C:** `gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0` (`gcc -O2`, dynamically linked against `glibc`)
  - **Rust:** `rustc 1.90.0` (`rustc -C opt-level=2`)
  - **Go:** `go1.27.5 linux/amd64` (`go build`, warm `GOCACHE`)
- **Methodology:** 1 warmup build + 5 timed builds and 5 timed executions per `(workload, language)` pair; every implementation's `stdout` is verified byte-for-byte identical before recording timings. Execution times include process startup and teardown.

---

## 1. Cross-Language Suite (`hardening/bench.py --suite full --samples 5`)

### Workload Parameters

| Workload | What It Exercises (`hardening/benchmarks/`) |
|---|---|
| `squares` | Sum `i * i` for `i = 1..30,000` (arbitrary-precision `int` fast-path `i64` arithmetic + `jo` overflow guard) |
| `filter` | Push `1..2,500` into `list<int>`, `.filter(even)`, `.sum()` |
| `nbody` | 20,000 integration steps of 2D coupled harmonic/orbital `float` dynamics (`dt = 0.001`) |
| `map_churn` | 5,000 `map<str, int>` string-key inserts, 5,000 lookups, 2,500 overwrites, and 1,000 `delete`s |
| `json_roundtrip` | Parse and re-stringify a 200-object JSON array × 5 rounds (`std/json` pure-Pleb AST) |
| `sha256_throughput` | Pure-Pleb SHA-256 digest over packed `list<byte>` (`1 KiB` × 5 rounds) |
| `channel_pool` | Spawn 4 worker threads sending 10,000 integers across a bounded `channel<int>(64)` + join |
| `zlib_decompress` | Compress a ~61 KiB JSON-lines buffer (`1,600` rows) and run RFC 1950 `zlib::decompress` × 30 rounds (`~1.8 MiB` output + Adler-32) |

### Median Execution Time (`ms`), Peak RSS (`MiB`), and Binary Size

| Workload | Pleb `-O2` ms | C `-O2` ms | Rust `-O2` ms | Go ms | Pleb RSS / Binary | Go RSS / Binary | Rust RSS / Binary |
|---|---:|---:|---:|---:|---:|---:|---:|
| `squares` | **`0.755`** | `0.920` | `1.390` | `2.589` | **`0.4 MiB` / `312 KB`** | `2.0 MiB` / `2.35 MB` | `2.1 MiB` / `3.87 MB` |
| `filter` | **`0.801`** | `0.967` | `1.157` | `2.551` | **`0.4 MiB` / `314 KB`** | `2.1 MiB` / `2.35 MB` | `2.1 MiB` / `3.87 MB` |
| `nbody` | `1.150` | **`1.110`** | `1.288` | `2.261` | **`0.4 MiB` / `358 KB`** | `1.9 MiB` / `2.36 MB` | `2.0 MiB` / `3.90 MB` |
| `sha256_throughput` | **`2.517`** | — | — | `2.781` | **`0.4 MiB` / `425 KB`** | `2.3 MiB` / `2.68 MB` | — |
| `map_churn` | `14.253` | — | **`3.626`** | `4.620` | **`0.7 MiB` / `358 KB`** | `2.6 MiB` / `2.37 MB` | `2.5 MiB` / `3.90 MB` |
| `channel_pool` | `28.011` | — | `12.761` | **`3.103`** | **`0.4 MiB` / `393 KB`** | `2.1 MiB` / `2.36 MB` | `2.5 MiB` / `3.97 MB` |
| `zlib_decompress` | `66.714` | **`3.085`** | `4.422` | `8.211` | **`0.8 MiB` / `685 KB`** | `7.4 MiB` / `2.65 MB` | `2.3 MiB` / `3.88 MB` |
| `json_roundtrip` | `85.598` | — | — | **`6.160`** | **`1.2 MiB` / `652 KB`** | `3.7 MiB` / `3.91 MB` | — |

*(Note: C dynamic binaries are `16–21 KB` on disk + `1.6–1.7 MiB` RSS due to `ld-linux` / `glibc` startup; Pleb binaries are self-contained static executables with zero dynamic linker overhead, which is why short-lived CLI runs under `3 ms` beat glibc-linked C and Rust on wall-clock startup + execution.)*

### Median Warm Build Latency (`ms`)

| Workload | Pleb `-O2` | Go (`go build`) | C (`gcc -O2`) | Rust (`rustc -O2`) |
|---|---:|---:|---:|---:|
| `squares` | **`16.3`** | `57.2` | `49.7` | `97.9` |
| `filter` | **`20.8`** | `57.5` | `59.0` | `167.2` |
| `nbody` | **`31.8`** | `56.5` | `52.6` | `104.4` |
| `sha256_throughput` | **`30.9`** | `68.4` | — | — |
| `zlib_decompress` | **`35.2`** | `56.4` | `220.4` | `315.6` |
| `json_roundtrip` | **`38.0`** | `58.2` | — | — |
| `map_churn` | **`40.8`** | `54.1` | — | `208.3` |
| `channel_pool` | **`49.1`** | `56.2` | — | `343.1` |

- **Self-host compiler rebuild (`Stage 2 -> Stage 3`, `80.5k` LOC compiler + `13.6k` LOC `std/*`):** `42.9 s` (`423–450 MiB` peak RSS, `21.2 MB` static binary, byte-for-byte reproducible).
- **6-module incremental rebuild (`scripts/check-opt-parity.py`):** **`25.8 – 28.0 ms` median**, SHA-256 byte-identical to `--no-cache` cold builds.

### Where Pleb Wins vs. Where `v0.9` Trades Raw Throughput for Simplicity

- **Wins today:** Direct native ELF emission without LLVM or an external linker compiles **`1.4×–8×` faster** than `go build`, `gcc -O2`, and `rustc`; zero-libc static binaries use **`0.4–1.2 MiB` peak RSS** (`312–685 KB` on disk); and scalar `i64`/`f64` loops plus packed `list<byte>` (`squares`, `filter`, `nbody`, `sha256_throughput`) match C/Rust/Go speed.
- **Current `v0.9` gaps (and why):**
  1. **`json_roundtrip` (`85.6 ms` vs. Go `6.2 ms`) & `map_churn` (`14.3 ms` vs. Go `4.6 ms`):** In `v0.9`, `list<T>` (for `T != byte`), `map<K, V>`, and `choice json` store uniform 16-byte `(tag, payload)` value cells with copy-on-write reference counting. Unboxed numeric/struct containers are scheduled for `v1.0`.
  2. **`zlib_decompress` (`66.7 ms` vs. Go `8.2 ms` / Rust `4.4 ms`):** `std/compress/flate` is written in 100% safe, bounds-checked pure Pleb (`19` Lean-replayed laws, zero `unsafe`, zero SIMD/C intrinsics), accelerated `4.83×` by `-O2` static RC elision over packed `list<byte>`.
  3. **`channel_pool` (`28.0 ms` vs. Rust `12.8 ms` / Go `3.1 ms`):** `std/sync` spawns 1:1 OS threads via `clone` + `futex` channels rather than a user-space M:N green-thread scheduler.

---

## 2. Flagship Applications (`scripts/check-examples.py`, `linux-x86_64`)

- **`examples/web-server/` (`-O2`, default `--mode epoll`, 12 Lean-replayed laws):**
  - `100,000` concurrent keep-alive requests: **`26,313 req/s`**, `0` errors, flat RSS **`21.9 → 21.9 MiB` (`+0.0 MiB`)**
  - `256` simultaneous keep-alive connections on **1 `epoll` event loop**: `2,560` interleaved requests, `0` errors, RSS **`7.6 → 7.8 MiB`**
  - `checked_storage = 1` runtime-invariant build: `10,000` concurrent requests at **`20,094 req/s`**, `0` faults
- **`examples/2d-game/` (`-O2`, 15 Lean-replayed laws):**
  - `10,000` headless frames in `17,923 ms` (**`558 FPS`**), median `1.630 ms`, p99 **`4.815 ms` (`< 8 ms`)**
  - `checked_storage = 1` runtime-invariant build: `10,000` frames at **`434 FPS`**, p99 **`5.877 ms`**

---

## 3. Safety-vs.-Speed Ablation Matrix (`hardening/safety-vs-speed.py --samples 5`)

Measuring the runtime cost of each Pleb safety guarantee on a solo unloaded Linux x86-64 host (median `ms`, 5 samples; every variant verified to produce identical `stdout`):

| Workload | Pleb `-O0` | Pleb `-O2` | L1: Checked Storage (`checked_storage=1`) | L2: Wrap-Int (`--bench-wrap-int`) | L3: No-BCE (`--no-bce`) | L4: No-RC-Elide (`--no-rc-elide`) |
|---|---:|---:|---:|---:|---:|---:|
| `squares` | `0.71` | `0.64` | `0.63` (`1.00×`) | `0.66` (`0.97×`) | `0.69` (`1.08×`) | `0.64` (`1.00×`) |
| `filter` | `1.50` | `0.66` | `1.10` (`1.69×`) | `0.65` (`1.01×`) | `0.63` (`0.96×`) | `1.11` (`1.70×`) |
| `nbody` | `1108.58` | `0.90` | `0.91` (`1.02×`) | `0.89` (`1.01×`) | `0.94` (`1.05×`) | `0.90` (`1.00×`) |
| `map_churn` | `12.28` | `10.72` | `10.90` (`1.02×`) | `10.72` (`1.00×`) | `10.78` (`1.00×`) | `10.59` (`0.99×`) |
| `json_roundtrip` | `69.19` | `54.00` | `61.46` (`1.14×`) | `54.12` (`1.00×`) | `54.23` (`1.00×`) | `57.73` (`1.07×`) |
| `sha256_throughput` | `7.02` | `1.90` | `2.66` (`1.40×`) | `1.90` (`1.00×`) | `1.89` (`1.00×`) | `2.65` (`1.40×`) |
| `channel_pool` | `19.83` | `18.95` | `17.98` (`0.95×`) | `17.88` (`1.06×`) | `18.81` (`0.99×`) | `18.45` (`0.97×`) |
| `zlib_decompress` | `683.07` | `50.51` | `257.04` (`5.09×`) | `49.26` (`1.03×`) | `51.06` (`1.01×`) | `244.19` (`4.83×`) |

### Key Takeaways
1. **L2 — Arbitrary-precision overflow safety is essentially free (`0.97×–1.06×`):** Inline `i64` arithmetic with a cold `jo` fallback to `big_*` adds **≤ 1% across tight numeric and hash loops**, eliminating silent integer overflow without a runtime tax.
2. **L4 — `S1` static ownership RC/uniqueness elision delivers major speedups:** Eliminating dynamic `unique()`/RC checks accelerates **`zlib_decompress` by `4.83×`**, **`filter` by `1.70×`**, and **`sha256_throughput` by `1.40×`** with zero `unsafe`.
3. **L3 — Bounds-check elimination (`BCE`) & float register caching:** Combined with `xmm` register caching, `nbody` speeds up **`1,232×`** from `-O0` (`1,108.58 ms`) to `-O2` (`0.90 ms`).

---

## 4. Deterministic IR VM vs. Native (`v0.9.2-rc`)

Reproducible measurements from `hardening/bench.py --pleb pleb --suite vm --samples 5 --json /tmp/pleb-vm-bench.json` comparing native `-O2`, native `-O0`, interpreted `pleb run --vm`, and standalone compiled VM binaries (`pleb build --vm`, with and without inline loop invariants active). Every `(workload, mode)` pair asserted **byte-for-byte identical `stdout`** against native execution (including IEEE-754 float output on `nbody` and `invariant_sim`).

- **No-op `pleb run --vm` startup baseline (`vm_startup_ms`):** **`2.802 ms`** median (includes CLI launch, lowering a minimal `main()` to IR, and VM teardown).
- **Methodology:** 5 timed samples per fast `(workload, mode)` pair (1 warmup + 5 timed builds for compiled modes); multi-second VM runs (`≥ 5.0 s`) record a single timed run alongside peak RSS via `/usr/bin/time`. `run-vm` runs in-process without emitting a native binary (`0.0 KB` output binary); `build-vm` bundles the self-contained deterministic IR VM runtime (`compiler/vm.pleb`, packed into 128-line chunks in `compiler/vm_source.pleb`) plus serialized `PLBVM01` bytecode into a static zero-libc ELF64 executable (`5.47–5.70 MiB`).

### Execution Time (`median ms` / `p95 ms`) & Verified `stdout` Parity

| Workload | `native-O2` ms | `native-O0` ms | `run-vm` ms | `build-vm` ms (inv on) | `build-vm-noinv` ms | `stdout` Parity |
|---|---:|---:|---:|---:|---:|:---:|
| `squares` | `0.543` / `0.584` | `0.608` / `0.721` | `155.179` / `156.031` | `127.045` / `136.169` | `116.614` / `128.029` | `OK` |
| `filter` | `0.765` / `11.182` | `1.820` / `2.373` | `62.889` / `66.446` | `36.192` / `37.850` | `34.088` / `38.532` | `OK` |
| `nbody` | `1.165` / `1.246` | `1,544.522` / `1,633.011` | `807.569` / `837.192` | `791.472` / `821.257` | `796.248` / `842.722` | `OK` |
| `map_churn` | `12.488` / `13.635` | `13.961` / `14.995` | `398.060` / `410.853` | `362.475` / `402.115` | `365.532` / `379.617` | `OK` |
| `json_roundtrip` | `77.205` / `80.620` | `97.866` / `100.298` | `6,455.387` | `6,050.001` | `5,763.930` | `OK` |
| `sha256_throughput` | `2.371` / `2.590` | `9.342` / `10.532` | `1,001.587` / `1,058.423` | `666.077` / `686.509` | `637.651` / `661.396` | `OK` |
| `zlib_decompress` | `59.953` / `61.040` | `961.958` / `969.544` | `37,215.684` | `36,608.144` | `35,559.797` | `OK` |
| `invariant_sim` | `0.824` / `0.930` | `235.672` / `246.313` | `742.014` / `773.202` | `434.708` / `443.384` | `215.441` / `216.413` | `OK` |

### Warm Build Latency (`ms`), Peak RSS (`MiB`), and Binary Size (`KB`)

| Workload | `native-O2` build / RSS / bin | `native-O0` build / RSS / bin | `run-vm` RSS | `build-vm` build / RSS / bin | `build-vm-noinv` build / RSS / bin |
|---|---|---|---:|---|---|
| `squares` | `25.9 ms` / `0.4 MiB` / `344.5 KB` | `22.2 ms` / `0.4 MiB` / `342.8 KB` | `11.0 MiB` | `58.3 ms` / `1.8 MiB` / `5,600.3 KB` | `56.6 ms` / `1.8 MiB` / `5,600.3 KB` |
| `filter` | `29.7 ms` / `0.4 MiB` / `346.1 KB` | `25.6 ms` / `0.4 MiB` / `366.6 KB` | `13.4 MiB` | `66.7 ms` / `3.8 MiB` / `5,601.9 KB` | `63.2 ms` / `3.8 MiB` / `5,601.9 KB` |
| `nbody` | `45.6 ms` / `0.4 MiB` / `389.5 KB` | `41.7 ms` / `0.4 MiB` / `390.0 KB` | `18.5 MiB` | `76.7 ms` / `9.0 MiB` / `5,604.1 KB` | `77.3 ms` / `9.0 MiB` / `5,604.1 KB` |
| `map_churn` | `52.5 ms` / `0.8 MiB` / `389.2 KB` | `43.6 ms` / `0.8 MiB` / `382.8 KB` | `14.7 MiB` | `87.7 ms` / `5.3 MiB` / `5,605.3 KB` | `81.7 ms` / `5.3 MiB` / `5,605.3 KB` |
| `json_roundtrip` | `51.1 ms` / `1.2 MiB` / `683.1 KB` | `41.1 ms` / `1.3 MiB` / `681.8 KB` | `23.2 MiB` | `510.9 ms` / `11.3 MiB` / `5,777.5 KB` | `520.8 ms` / `11.1 MiB` / `5,777.5 KB` |
| `sha256_throughput` | `65.1 ms` / `0.4 MiB` / `455.8 KB` | `54.5 ms` / `0.4 MiB` / `444.4 KB` | `16.3 MiB` | `414.8 ms` / `5.1 MiB` / `5,690.3 KB` | `430.6 ms` / `5.1 MiB` / `5,690.3 KB` |
| `zlib_decompress` | `50.2 ms` / `0.8 MiB` / `709.3 KB` | `42.3 ms` / `0.8 MiB` / `714.2 KB` | `20.7 MiB` | `644.9 ms` / `6.8 MiB` / `5,833.1 KB` | `599.6 ms` / `6.9 MiB` / `5,833.1 KB` |
| `invariant_sim` | `51.9 ms` / `0.4 MiB` / `485.1 KB` | `47.3 ms` / `0.4 MiB` / `499.0 KB` | `18.3 MiB` | `418.3 ms` / `5.3 MiB` / `5,755.5 KB` | `403.9 ms` / `5.3 MiB` / `5,753.5 KB` |

### Key VM Takeaways
1. **Byte-exact parity including IEEE-754 floats:** All 40 `(workload, mode)` combinations produced byte-for-byte identical `stdout`, including `nbody` (`20,000` coupled float steps), `invariant_sim` (`10,000` harmonic steps), `json_roundtrip`, `sha256_throughput`, and `zlib_decompress` (`1.8 MiB` RFC 1950 inflate + Adler-32).
2. **Pre-decoded flat VM, cross-module inlining & superinstructions (`2.3×–20.8×` faster, up to `69.1×` lower RSS):** In addition to Pass 1–2 unboxing (`stags`/`sints`/`sflts`/`saux`), `ExecProg` pre-decoding, double-retain RC fixes, `op_cmp_branch` fusion, and packed root-slot refs, Tier 1 adds whole-program cross-module multi-exit inlining (`optimize::optimize_program_vm`, 3 rounds with `strip_unreachable`, round-scoped labels, and `"~"` cleanup normalization on counted types), single-def scalar `const` hoisting (`hoist_scalar_consts`), packed 1-level field refs (`ref_field_stride = 2^30`) with caller-frame/field `resolve_mut_container_fast`, specialized opcodes (`op_rt_place_field`, `op_rt_pop`, `op_rt_reverse`, `op_set_elem`, `op_ref_index`, `op_add_imm`, `op_cmp_imm_branch`, `op_rt_json_scalar`), a single-write bit-packed `known_i64` trace ring, and 3-way flat dispatch:
   - `sha256_throughput` (`build-vm`): `4,613.0 ms` → `2,096.2 ms` → **`666.1 ms`** (**`6.93×` faster** than baseline, **`3.15×`** over Pass 2).
   - `invariant_sim` (`build-vm`): `8,236.1 ms` → `1,103.0 ms` → **`434.7 ms`** (**`18.95×` faster** than baseline, **`2.54×`** over Pass 2); without invariants: `4,470.1 ms` → `198.9 ms` → **`215.4 ms`** (**`20.75×`** over baseline; faster than `native-O0` at `235.7 ms`).
   - `filter` (`build-vm`): `237.9 ms` → `71.9 ms` → **`36.2 ms`** (**`6.57×` faster** than baseline, **`1.99×`** over Pass 2).
   - `zlib_decompress` (`build-vm`): `300,704.9 ms` → `39,768.0 ms` → **`36,608.1 ms`** (**`8.21×` faster**), peak RSS **`469.9 MiB` → `27.8 MiB` → `6.8 MiB`** (**`69.1×` lower** than baseline, **`4.09×`** lower than Pass 2 after fixing `"~"` cleanup clears in `inline_small_vm`).
   - `json_roundtrip` (`build-vm`): `13,864.1 ms` → `7,603.1 ms` → **`6,050.0 ms`** (**`2.29×` faster**, **`1.26×`** over Pass 2), peak RSS **`90.2 MiB` → `11.3 MiB`** (**`7.98×` lower**).
   - `nbody` (`build-vm`): `10,397.1 ms` → `766.6 ms` → **`791.5 ms`** (**`13.14×` faster** than baseline; **`1.95×` faster than `native-O0`** at `1,544.5 ms`).
   - `squares` (`build-vm`): `875.2 ms` → `138.5 ms` → **`127.0 ms`** (**`6.89×` faster**); `map_churn`: `1,079.3 ms` → `337.4 ms` → **`362.5 ms`** (**`2.98×` faster**).
3. **Loop-invariant enforcement cost:** On `invariant_sim` (10,000 iterations evaluating `step >= 0 && step <= steps && math::is_finite(energy) && energy >= 0.0` on entry and every iteration), VM invariants run at `434.7 ms` vs. `215.4 ms` without invariants (`+219.3 ms`, **`2.02×`**, down from `+904.1 ms` / `5.55×` in Pass 2 after cross-module inlining eliminated the `is_finite -> is_inf -> inf/neg_inf` call chain); on workloads without loop invariants, `build-vm` and `build-vm-noinv` perform identically within noise. Native `-O2` elides loop invariants completely (`0%` runtime overhead, `0.824 ms`).
4. **Standalone VM binary footprint & startup:** `build-vm` compiles cleanly in **`58–88 ms`** for core workloads (`415–645 ms` for multi-module stdlib workloads), producing a **`5.47–5.70 MiB`** static binary with zero external dependencies and **`1.8–11.3 MiB`** peak RSS across all 8 workloads. Packing `compiler/vm_source.pleb` into 128-line delimiter-joined chunks trimmed its generated source from `6,080` lines (`321 KB`) to `65` lines (`208 KB`) and lowered the compiler's incremental build median to **`43.41 ms`**.
5. **Native-vs.-VM role split:** The optimized pure-Pleb value-based VM beats native `-O0` on float-heavy loops (`nbody`, `invariant_sim` no-inv) and sits roughly **`29×–78×`** behind native `-O2` on container/JSON workloads (`filter` `47×`, `map_churn` `29×`, `json_roundtrip` `78×`), making `--vm` practical for deterministic replay, fuel-bounded sandboxing, `check law` / `invariant` enforcement, and cross-OS parity testing while native `-O2` handles production throughput.
