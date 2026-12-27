# `std/unicode`

Unicode scalar value classification and ASCII case conversion.

Verified laws (Lean 4.34.0 replayed): **11**

## Functions
- `func is_surrogate(r: int) bool` — Returns true when r is a UTF-16 surrogate code point (U+D800..U+DFFF).
- `func is_valid_rune(r: int) bool` — Returns true when r is a valid Unicode scalar value (0..0x10FFFF, excluding surrogates).
- `func is_ascii(r: int) bool` — Returns true when r is a 7-bit ASCII code point (0..127).
- `func is_digit(r: int) bool` — Returns true when r is an ASCII decimal digit ('0'..'9').
- `func is_hex_digit(r: int) bool` — Returns true when r is an ASCII hexadecimal digit ('0'..'9', 'A'..'F', 'a'..'f').
- `func is_upper(r: int) bool` — Returns true when r is an ASCII uppercase letter ('A'..'Z').
- `func is_lower(r: int) bool` — Returns true when r is an ASCII lowercase letter ('a'..'z').
- `func is_letter(r: int) bool` — Returns true when r is an ASCII letter ('A'..'Z' or 'a'..'z').
- `func is_alnum(r: int) bool` — Returns true when r is an ASCII alphanumeric character.
- `func is_space(r: int) bool` — Returns true when r is whitespace (ASCII space/tab/LF/VT/FF/CR, NBSP, or U+3000).
- `func is_control(r: int) bool` — Returns true when r is an ASCII control character (0..31 or 127).
- `func is_print(r: int) bool` — Returns true when r is a printable ASCII character (32..126).
- `func is_punct(r: int) bool` — Returns true when r is an ASCII punctuation character.
- `func to_lower(r: int) int` — Maps ASCII uppercase letters to lowercase; leaves all other runes unchanged.
- `func to_upper(r: int) int` — Maps ASCII lowercase letters to uppercase; leaves all other runes unchanged.
- `func sanitize_rune(r: int) int` — Maps a Unicode scalar value to a replacement character (U+FFFD) when invalid.

## Verified Laws
- `law surrogate_not_valid` (L93)
- `law ascii_boundaries_valid` (L110)
- `law negative_not_valid_rune` (L118)
- `law above_max_not_valid_rune` (L130)
- `law max_unicode_valid` (L142)
- `law digit_is_hex_digit` (L151)
- `law letter_implies_alnum` (L168)
- `law to_lower_on_upper` (L180)
- `law to_upper_on_lower` (L197)
- `law case_conversion_samples` (L214)
- `law sanitize_preserves_valid` (L223)
