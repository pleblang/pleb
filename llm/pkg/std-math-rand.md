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
