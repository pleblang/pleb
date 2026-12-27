# `std/maps`

Helper operations for string-keyed maps with deterministic sorted iteration.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func insert_size_bound(n: int, existed: bool) int` — Pure helper: count bound after inserting a key into a map of size n.
- `func delete_size_bound(n: int, existed: bool) int` — Pure helper: count bound after deleting a key from a map of size n.
- `func keys_sorted_si(m: &map<str, int>) list<str>` — Returns the keys of a map<str, int> sorted lexicographically.
- `func keys_sorted_ss(m: &map<str, str>) list<str>` — Returns the keys of a map<str, str> sorted lexicographically.
- `func values_si(m: &map<str, int>) list<int>` — Returns the values of a map<str, int> ordered by sorted key.
- `func values_ss(m: &map<str, str>) list<str>` — Returns the values of a map<str, str> ordered by sorted key.
- `func contains_si(m: &map<str, int>, key: str) bool` — Returns true when key exists in map<str, int>.
- `func contains_ss(m: &map<str, str>, key: str) bool` — Returns true when key exists in map<str, str>.
- `func get_or_si(m: &map<str, int>, key: str, fallback: int) int` — Looks up key in map<str, int>, returning fallback when absent.
- `func get_or_ss(m: &map<str, str>, key: str, fallback: str) str` — Looks up key in map<str, str>, returning fallback when absent.
- `func merge_si(base: map<str, int>, overrides: &map<str, int>) map<str, int>` — Returns a merged map<str, int> where entries in overrides take precedence over base.
- `func merge_ss(base: map<str, str>, overrides: &map<str, str>) map<str, str>` — Returns a merged map<str, str> where entries in overrides take precedence over base.
- `func equal_si(a: &map<str, int>, b: &map<str, int>) bool` — Returns true when two map<str, int> values have identical keys and values.
- `func equal_ss(a: &map<str, str>, b: &map<str, str>) bool` — Returns true when two map<str, str> values have identical keys and values.

## Verified Laws
- `law insert_size_cases` (L136)
- `law insert_then_delete_samples` (L143)
- `law delete_size_cases` (L153)
- `law delete_absent_preserves_size` (L168)
