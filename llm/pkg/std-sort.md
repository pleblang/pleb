# `std/sort`

Iterative O(n log n) sorting and binary search over lists.

Verified laws (Lean 4.34.0 replayed): **8**

## Functions
- `func mid_point(lo: int, hi: int) int` — Pure helper: midpoint of [lo, hi) avoiding overflow.
- `func cmp_int(a: int, b: int) int` — Pure helper: 3-way integer comparison (-1, 0, 1).
- `func sorted_canonical(xs: list<int>) list<int>` — Pure helper: sorted-ints wrapper for algebraic laws.
- `func is_sorted_ints(xs: &list<int>) bool` — Returns true when xs is sorted in non-decreasing order.
- `func is_sorted_strs(xs: &list<str>) bool` — Returns true when xs is sorted in non-decreasing lexicographical order.
- `func ints(xs: list<int>) list<int>` — Sorts a list of integers in ascending order (stable, iterative).
- `func ints_by(xs: list<int>, less: func(int, int) bool) list<int>` — Sorts a list of integers using a custom `less(a, b)` comparator (bottom-up mergesort, O(n log n)).
- `func strs(xs: list<str>) list<str>` — Sorts a list of strings in ascending lexicographical order (bottom-up mergesort, O(n log n)).
- `func strs_by(xs: list<str>, less: func(str, str) bool) list<str>` — Sorts a list of strings using a custom comparator (bottom-up mergesort, O(n log n)).
- `func floats(xs: list<float>) list<float>` — Sorts a list of floats in ascending order (bottom-up mergesort, O(n log n)).
- `func search_ints(xs: &list<int>, target: int) int` — Lower-bound binary search on a sorted list of integers: smallest index i where xs[i] >= target.
- `func binary_search_ints(xs: &list<int>, target: int) (int, bool)` — Binary search on a sorted list of integers, returning (index, found).
- `func search_strs(xs: &list<str>, target: str) int` — Lower-bound binary search on a sorted list of strings.
- `func binary_search_strs(xs: &list<str>, target: str) (int, bool)` — Binary search on a sorted list of strings, returning (index, found).

## Verified Laws
- `law cmp_int_reflexive` (L249)
- `law cmp_int_antisymmetric` (L256)
- `law cmp_int_bounds` (L273)
- `law cmp_int_zero_iff_equal` (L290)
- `law mid_point_equal` (L307)
- `law mid_point_samples` (L314)
- `law mid_point_even_samples` (L322)
- `law sorted_canonical_idempotent` (L329)
