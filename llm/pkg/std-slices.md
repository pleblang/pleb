# `std/slices`

Common list and slice helpers for ints, strings, and bytes.

Verified laws (Lean 4.34.0 replayed): **8**

## Functions
- `func concat_ints(a: list<int>, b: list<int>) list<int>` — Pure helper: concatenates two integer lists.
- `func prepend_int(x: int, xs: list<int>) list<int>` — Pure helper: prepends an element to an integer list.
- `func append_int(xs: list<int>, x: int) list<int>` — Pure helper: appends an element to an integer list.
- `func sum_ints(xs: list<int>) int` — Pure helper: sum of all integers in xs.
- `func is_nonneg(x: int) bool` — Pure helper: checks whether x is non-negative.
- `func keep_nonneg(xs: list<int>) list<int>` — Pure helper: filters non-negative integers preserving order.
- `func index_int(xs: &list<int>, target: int) int` — Returns the first index of target in xs, or -1 if absent.
- `func contains_int(xs: &list<int>, target: int) bool` — Returns true when target appears in xs.
- `func index_str(xs: &list<str>, target: str) int` — Returns the first index of target in xs, or -1 if absent.
- `func contains_str(xs: &list<str>, target: str) bool` — Returns true when target appears in xs.
- `func equal_ints(a: &list<int>, b: &list<int>) bool` — Returns true when a and b contain identical integers.
- `func equal_strs(a: &list<str>, b: &list<str>) bool` — Returns true when a and b contain identical strings.
- `func equal_bytes(a: &list<byte>, b: &list<byte>) bool` — Returns true when a and b contain identical bytes.
- `func reverse_ints(xs: list<int>) list<int>` — Returns a new list with elements of xs in reverse order.
- `func reverse_strs(xs: list<str>) list<str>` — Returns a new list with string elements in reverse order.
- `func min_int(xs: &list<int>) opt<int>` — Returns the minimum integer in xs, or opt.none if xs is empty.
- `func max_int(xs: &list<int>) opt<int>` — Returns the maximum integer in xs, or opt.none if xs is empty.
- `func unique_sorted_ints(xs: &list<int>) list<int>` — Removes consecutive duplicate integers from a sorted list.
- `func unique_sorted_strs(xs: &list<str>) list<str>` — Removes consecutive duplicate strings from a sorted list.
- `func concat_strs(a: list<str>, b: list<str>) list<str>` — Concatenates two string lists.

## Verified Laws
- `law concat_ints_len` (L147)
- `law concat_ints_nil_right` (L162)
- `law concat_ints_assoc` (L177)
- `law prepend_int_len` (L193)
- `law append_int_len` (L200)
- `law sum_ints_concat` (L215)
- `law sum_ints_prepend` (L230)
- `law keep_nonneg_distributes` (L237)
