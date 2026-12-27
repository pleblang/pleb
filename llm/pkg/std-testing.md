# `std/testing`

Table-driven test assertions, failure reporting, and microbenchmark timing helpers.

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `struct T` (L9): Test context accumulating assertion pass counts and failure diagnostics.

## Functions
- `func total_checks(passed: int, failed: int) int` — Pure helper: total assertions executed (passed + failed).
- `func suite_passed(failed: int) bool` — Pure helper: true when zero assertions failed.
- `func suite_exit_code(failed: int) int` — Pure helper: exit status for a test suite (0 on pass, 1 on failure).
- `func new(suite: str) T` — Creates a new test context for suite.
- `func fail(t: &mut T, msg: str)` — Records an explicit failure message.
- `func assert_true(t: &mut T, label: str, cond: bool)` — Asserts that cond is true.
- `func assert_eq_int(t: &mut T, label: str, got: int, want: int)` — Asserts two integers are equal.
- `func assert_eq_str(t: &mut T, label: str, got: str, want: str)` — Asserts two strings are equal.
- `func assert_eq_bool(t: &mut T, label: str, got: bool, want: bool)` — Asserts two booleans are equal.
- `func assert_eq_bytes(t: &mut T, label: str, got: &list<byte>, want: &list<byte>)` — Asserts two byte lists are identical.
- `func assert_noerr(t: &mut T, label: str, problem: err)` — Asserts that problem == noerr.
- `func assert_err(t: &mut T, label: str, problem: err)` — Asserts that problem != noerr.
- `func ok(t: &T) bool` — Returns true when no failures were recorded.
- `func finish(t: &T) err` — Prints a summary and returns noerr on pass, or an error listing all failures.
- `func bench_once(f: func()) (int, err)` — Measures elapsed monotonic nanoseconds for one invocation of f().

## Verified Laws
- `law total_checks_comm` (L133)
- `law suite_exit_code_matches_pass` (L140)
- `law suite_exit_code_binary` (L152)
- `law zero_failures_passes` (L164)
