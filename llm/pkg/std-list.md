# `std/list`

Verified laws (Lean 4.34.0 replayed): **5**

## Functions
- `func empty_ints() list<int>`
- `func sum(values: list<int>) int`
- `func append(values: list<int>, value: int) list<int>`
- `func sort_ints(values: list<int>) list<int>`
- `func positive(value: int) bool`
- `func filter_positive(values: list<int>) list<int>`

## Verified Laws
- `law sum_is_zero_for_empty` (L10)
- `law sum_cons` (L17)
- `law len_push` (L24)
- `law filter_preserves_order` (L39)
- `law sort_is_idempotent` (L56)
