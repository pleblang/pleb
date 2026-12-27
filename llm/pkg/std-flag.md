# `std/flag`

Command-line flag parser supporting --flag, --flag=val, -flag, and `--` terminator.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `choice ArgKind` (L7): Classification of a raw CLI argument token.
- `struct FlagSet` (L15): Defined CLI flag set with parsed values and trailing positional arguments.

## Functions
- `func classify_prefix_code(code: int) ArgKind` — Pure helper: maps leading-dash classification code to ArgKind.
- `func classify_arg(token: str) ArgKind` — Classifies a raw CLI token.
- `func is_flag_kind(k: ArgKind) bool` — Pure helper: returns true when token triggers flag parsing.
- `func flag_prefix_len(k: ArgKind) int` — Pure helper: prefix byte count stripped from a flag token.
- `func new(name: str) FlagSet` — Creates an empty FlagSet with the given program or subcommand name.
- `func define_bool(fs: &mut FlagSet, name: str, def: bool, usage: str)` — Registers a boolean flag with a default value and help string.
- `func define_int(fs: &mut FlagSet, name: str, def: int, usage: str)` — Registers an integer flag with a default value and help string.
- `func define_str(fs: &mut FlagSet, name: str, def: str, usage: str)` — Registers a string flag with a default value and help string.
- `func parse(fs: &mut FlagSet, argv: list<str>) err` — Parses argv against registered flags, storing trailing arguments in fs.args.
- `func get_bool(fs: &FlagSet, name: str) bool` — Returns the parsed value of a boolean flag (false if unknown).
- `func get_int(fs: &FlagSet, name: str) int` — Returns the parsed value of an integer flag (0 if unknown).
- `func get_str(fs: &FlagSet, name: str) str` — Returns the parsed value of a string flag ("" if unknown).
- `func rest_args(fs: &FlagSet) list<str>` — Returns the remaining positional arguments after flag parsing.
- `func usage_text(fs: &FlagSet) str` — Renders a human-readable usage summary for all registered flags.

## Verified Laws
- `law flag_prefix_len_bounds` (L198)
- `law flag_prefix_positive_for_flags` (L218)
- `law terminator_not_flag` (L238)
- `law short_and_long_are_flags` (L245)
- `law classify_terminator_and_dash` (L252)
- `law classify_prefix_lengths` (L262)
