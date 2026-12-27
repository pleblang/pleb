# `std/strconv`

String conversions for integers, booleans, floats, and quoted strings.

Verified laws (Lean 4.34.0 replayed): **11**

## Functions
- `func valid_base(base: int) bool` — Pure helper: returns true when base is a valid radix in 2..36.
- `func digit_value(b: int) int` — Pure helper: decodes an ASCII byte into its digit value (0..35), or -1 if not alphanumeric.
- `func digit_ascii(d: int) int` — Pure helper: encodes a digit value (0..35) to lowercase ASCII byte, or 63 ('?') if invalid.
- `func apply_sign(neg: bool, mag: int) int` — Pure helper: applies a sign flag to a non-negative magnitude.
- `func parse_int(text: str, base: int) (int, err)` — Parses an integer in the given base (2..36), supporting optional leading +/-.
- `func atoi(text: str) (int, err)` — Parses a base-10 integer string.
- `func format_int(n: int, base: int) (str, err)` — Formats an integer in the given base (2..36), using lowercase letters for digits >= 10.
- `func itoa(n: int) str` — Formats an integer in base 10.
- `func parse_bool(text: str) (bool, err)` — Parses a boolean ("true", "false", "1", "0", "t", "f", "T", "F", "TRUE", "FALSE").
- `func format_bool(flag: bool) str` — Formats a boolean as "true" or "false".
- `func parse_float(text: str) (float, err)` — Parses a floating-point string into an IEEE-754 float.
- `func format_float(x: float) str` — Formats a floating-point value as a string.
- `func quote(text: str) str` — Returns a double-quoted string with backslash escapes for control characters, quotes, and backslashes.
- `func unquote(text: str) (str, err)` — Unquotes a double-quoted string produced by quote().

## Verified Laws
- `law valid_base_bounds` (L201)
- `law valid_base_rejects_lt2` (L209)
- `law valid_base_rejects_gt36` (L221)
- `law digit_roundtrip_decimal_samples` (L233)
- `law digit_roundtrip_alpha_samples` (L241)
- `law digit_value_decimal_exact` (L249)
- `law digit_value_upper_lower_samples` (L266)
- `law digit_value_invalid_negative` (L274)
- `law apply_sign_false_identity` (L296)
- `law apply_sign_neg_exact` (L303)
- `law apply_sign_involution_samples` (L310)
