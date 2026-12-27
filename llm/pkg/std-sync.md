# `std/sync`

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct Semaphore` (L2): Channel-backed counting semaphore (permits > 0).
- `struct Mutex` (L8): Channel-backed mutual exclusion lock built from a 1-permit Semaphore.
- `struct WaitGroup` (L13): Channel-backed WaitGroup awaiting `count` worker completions.
- `struct Once` (L19): Channel-backed one-shot initialization gate.

## Functions
- `func send_int(channel_value: channel<int>, value: int) err` — Sends an integer value on a typed channel.
- `func valid_capacity(cap: int) bool` — Pure helper: validates semaphore / channel capacity (> 0).
- `func wg_next_count(cur: int, delta: int) int` — Pure helper: updates a WaitGroup pending count safely (clamped >= 0).
- `func sem_new(permits: int) (Semaphore, err)` — Creates a counting Semaphore initialized with `permits` available tokens.
- `func sem_acquire(sem: &Semaphore) err` — Acquires one permit from the Semaphore, blocking until available.
- `func sem_release(sem: &Semaphore) err` — Releases one permit back to the Semaphore.
- `func mutex_new() (Mutex, err)` — Creates an unlocked Mutex.
- `func mutex_lock(m: &Mutex) err` — Acquires the Mutex.
- `func mutex_unlock(m: &Mutex) err` — Releases the Mutex.
- `func wg_new(total: int) (WaitGroup, err)` — Creates a WaitGroup expecting `total` calls to wg_done().
- `func wg_done(wg: &WaitGroup) err` — Signals completion of one WaitGroup task.
- `func wg_wait(wg: &mut WaitGroup) err` — Blocks until all `count` tasks have signaled wg_done().
- `func once_new() (Once, err)` — Creates a Once gate with a single execution token.
- `func once_claim(o: &Once) bool` — Returns true for the single winning caller of once_claim(), false for all subsequent callers.

## Verified Laws
- `law valid_capacity_positive` (L124)
- `law valid_capacity_rejects_nonpos` (L131)
- `law wg_next_count_clamps_negative` (L143)
- `law wg_next_count_samples` (L158)
