# `std/html`

HTML escaping, entity unescaping, and safe markup helpers.

Verified laws (Lean 4.34.0 replayed): **4**

## Functions
- `func needs_html_escape(b: int) bool` — Pure helper: returns true when ASCII byte must be HTML-escaped (& < > " ').
- `func escaped_byte_len(b: int) int` — Pure helper: escaped entity byte length for an ASCII byte.
- `func escape(text: str) str` — Escapes HTML special characters (&, <, >, ", ') to prevent XSS injection.
- `func unescape(text: str) str` — Unescapes standard named/numeric HTML entities (&amp;, &lt;, &gt;, &quot;, &#39;, &#x27;).
- `func element(tag_name: str, inner_text: str) str` — Wraps escaped inner content inside an HTML element tag.
- `func strip_tags(text: str) str` — Strips HTML tags from text, returning plain text content.

## Verified Laws
- `law html_special_chars_escaped` (L84)
- `law html_plain_ascii_unescaped` (L92)
- `law escaped_byte_len_bounds` (L100)
- `law escaped_entity_lengths_exact` (L132)
