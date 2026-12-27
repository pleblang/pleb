# `std/path`

Slash-separated POSIX path manipulation, normalization, and glob matching.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `choice SegmentKind` (L7): Classification of a single path segment during lexical normalization.

## Functions
- `func classify_segment(seg: str) SegmentKind` — Pure helper: classifies a single path segment.
- `func next_depth(depth: int, is_abs: bool, kind: SegmentKind) int` — Pure helper: computes updated stack depth when normalizing a path segment.
- `func keeps_segment(kind: SegmentKind) bool` — Pure helper: returns true when a segment needs to be emitted onto the normalized stack.
- `func normalize_sep(path: str) str` — Normalizes backslashes to forward slashes.
- `func is_abs(path: str) bool` — Returns true when path starts with '/'.
- `func clean(path: str) str` — Lexically normalizes path, removing redundant slashes, '.', and resolving '..'.
- `func join(a: str, b: str) str` — Joins two path elements and cleans the result.
- `func join_all(parts: list<str>) str` — Joins a list of path elements and cleans the result.
- `func split(path: str) (str, str)` — Splits path into (dir, file) immediately following the final slash.
- `func dir(path: str) str` — Returns all but the last element of path, cleaned.
- `func base(path: str) str` — Returns the last element of path.
- `func ext(path: str) str` — Returns the file name extension (including leading '.'), or "" if none.
- `func has_prefix(path: str, prefix: str) bool` — Returns true when cleaned path has prefix as a leading path component boundary.
- `func match_glob(pattern: str, name: str) (bool, err)` — Linear-time iterative glob matcher supporting '*' (any bytes except '/'), '?' (one non-'/' byte).

## Verified Laws
- `law next_depth_dotdot_positive` (L175)
- `law next_depth_empty_unchanged` (L190)
- `law next_depth_dot_unchanged` (L197)
- `law next_depth_normal_increments` (L204)
- `law next_depth_normal_then_dotdot_samples` (L211)
- `law next_depth_abs_root_dotdot_stays_zero` (L220)
- `law keeps_segment_only_normal` (L227)
- `law classify_special_segments` (L235)
