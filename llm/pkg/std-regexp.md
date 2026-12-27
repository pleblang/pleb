# `std/regexp`

Linear-time Thompson NFA regular expression engine (guaranteed O(n * m), zero backtracking).

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct State` (L9): NFA instruction opcodes:
- `struct CharClass` (L17): Character class matcher storing negated flag and inclusive ASCII ranges (lo, hi).
- `struct Regex` (L23): Compiled Thompson NFA regular expression.

## Functions
- `func valid_opcode(op: int) bool` — Pure helper: validates NFA opcode tag (0..7).
- `func in_range(b: int, lo: int, hi: int) bool` — Pure helper: checks whether byte b matches inclusive range [lo, hi].
- `func apply_negation(matched: bool, negated: bool) bool` — Pure helper: applies optional negation to a character class match result.
- `func is_word_digit(b: int) bool` — Pure helper: checks whether byte b is a regex ASCII digit ('0'..'9').
- `func is_word_byte(b: int) bool` — Pure helper: checks whether byte b is a regex word byte ([A-Za-z0-9_]).
- `func is_ws_byte(b: int) bool` — Pure helper: checks whether byte b is regex whitespace (space/tab/LF/CR).
- `func tokenize(pattern: str) (list<(int, int)>, list<CharClass>, err)` — Parser tokens: kind: 0=lit, 1=any, 2=class, 3=lparen, 4=rparen, 5=alt, 6=star, 7=plus,
- `func can_end_atom(k: int) bool`
- `func can_start_atom(k: int) bool`
- `func insert_concats(toks: &list<(int, int)>) list<(int, int)>`
- `func prec(k: int) int`
- `func to_postfix(toks: &list<(int, int)>) (list<(int, int)>, err)`
- `func patch_list(states: &mut list<State>, outs: list<(int, int)>, target: int)`
- `func compile(pattern: str) (Regex, err)` — Compiles a regular expression pattern into a linear-time Thompson NFA.
- `func add_state( re:    &Regex, list:  &mut list<int>, marks: &mut list<int>, gen:   int, sid:   int, pos:   int, n:     int )`
- `func class_matches(cls: &CharClass, b: int) bool`
- `func match_at(re: &Regex, bs: &list<byte>, start_pos: int) (int, bool)` — Attempts a leftmost-longest match starting at start_pos, returning (end_pos, matched).
- `func find(re: &Regex, text: str) (int, int, bool)` — Finds the first match of re anywhere in text, returning (start, end, matched) in O(n * m) time.
- `func is_match(re: &Regex, text: str) bool` — Returns true when re matches anywhere inside text.
- `func find_all(re: &Regex, text: str) list<str>` — Finds all non-overlapping matches of re in text.
- `func replace_all(re: &Regex, text: str, replacement: str) str` — Replaces every non-overlapping match of re in text with replacement.

## Verified Laws
- `law opcode_bounds` (L518)
- `law apply_negation_involution` (L525)
- `law apply_negation_false_identity` (L539)
- `law in_range_singleton` (L546)
- `law word_digit_implies_word_byte` (L553)
- `law ws_bytes_standard` (L570)
