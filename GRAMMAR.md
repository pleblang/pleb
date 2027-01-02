# Grammar

EBNF. Terminals are in `UPPER_SNAKE` or quoted. Non-terminals are lowercase. This grammar is unambiguous; the parser is LL(1) except where noted.

## Tokens

```
IDENT        = [a-z][a-z0-9_]*
UPPER_IDENT  = [A-Z][a-zA-Z0-9_]*
INT          = digit+ | "0x" hexdigit+
FLOAT        = digit+ "." digit+ (exp?) | "." digit+ (exp?)
exp          = ("e"|"E") ("+"|"-")? digit+
STR          = '"' char* '"'          # escapes: \", \\, \n, \r, \t
BYTE         = "0x" hexdigit* hexdigit
KEYWORD      = one of: func if else for return import type law
               proof auto struct choice const break continue in
```

## Programs

```
program     = import* item*
import      = "import" IDENT ("/" IDENT)* NL
item        = const_decl | type_decl | struct_decl | choice_decl
            | func_decl | law_decl | check_law_decl | proof_decl
```

## Constants and types

```
const_decl  = "const" IDENT "=" expr NL
type_decl   = "type" IDENT "=" type NL

type        = PRIMITIVE            # int float bool byte str err
            | IDENT | UPPER_IDENT  # a named type
            | "(" type ("," type)* ")"      # tuple: (int, str)
            | "list"  "<" type ">"
            | "map"   "<" type "," type ">"
            | "opt"   "<" type ">"
            | "channel" "<" type ">"
            | "handle" "<" type ">"
            | "&" type
            | "&" "mut" type
            | "func" "(" (type ("," type)*)? ")" rettype?

struct_decl = "struct" UPPER_IDENT "{" field+ "}"
field       = IDENT ":" type ","

choice_decl = "choice" UPPER_IDENT "{" variant+ "}"
variant     = IDENT ("(" type ("," type)* ")")? ","
```

## Functions

```
func_decl   = "func" IDENT "(" params? ")" rettype? block

params      = param ("," param)*
param       = IDENT ":" type

rettype     = type                      # single return
            | "(" type ("," type)* ")" # multiple returns (must end in err if fallible)

block       = "{" invariant_stmt* stmt* "}"
invariant_stmt = "invariant" "{" expr "}" NL
```

## Statements

```
stmt        = decl | assign | expr_stmt | if_stmt | for_stmt
            | return_stmt | break_stmt | continue_stmt

decl        = IDENT ":=" expr NL
            | IDENT ":" type "=" expr NL
            | IDENT ":" type NL         # declaration with zero/default value

assign      = lvalue "=" expr NL
lvalue      = IDENT | lvalue "." IDENT | lvalue "[" expr "]"

expr_stmt   = expr NL

if_stmt     = "if" expr block ("else" (if_stmt | block))?
for_stmt    = "for" cond_form block
            | "for" init? ";" cond_form? ";" post? block
            | "for" block
            | "for" range_form "in" expr block
cond_form   = expr                        # condition-only loop
init        = decl | assign
post        = assign
range_form  = IDENT
            | IDENT "," IDENT             # value, index
return_stmt = "return" (expr ("," expr)*)? NL
break_stmt  = "break" NL
continue_stmt = "continue" NL
```

## Expressions

Precedence, high to low:

```
primary     = INT | FLOAT | BYTE | STR | "true" | "false"
            | "noerr" | "error" "(" args? ")"
            | IDENT
            | "(" (expr ("," expr)* ","?)? ")"
            | "if" expr "{" expr "}" "else" "{" expr "}"
            | ("case" | "match") expr "{" (expr "=>" expr ",")* "}"
            | "func" "(" params? ")" rettype? block
            | "[" (expr ("," expr)* ","?)? "]"            # list literal
            | UPPER_IDENT "{" field_init* "}"     # struct literal
            | "map" "<" type "," type ">" "{" entry* "}"

postfix     = primary ("." (IDENT | INT) | "::" IDENT
            | "[" expr "]" | "(" args? ")")*
args        = expr ("," expr)*

unary       = ("-" | "!" | "&" | "&" "mut") unary | postfix
mul         = unary (("*" | "/" | "%") unary)*
add         = mul ( ("+" | "-") mul )*
cmp         = add ( ("==" | "!=" | "<" | "<=" | ">" | ">=") add )*
and         = cmp ("&&" cmp)*
or          = and ("||" and)*
expr        = or
```

## Struct literal field init

```
field_init  = IDENT ":" expr ","
```

## Map literal entry

```
entry       = expr ":" expr ","
```

## Laws and proofs

```
law_decl    = "law" IDENT ("(" binder ("," binder)* ")")? "{" law_body "}"
check_law_decl = "check" "law" IDENT ("(" binder ("," binder)* ")")? "{" law_body "}"
law_body    = ("for" binder ("," binder)* ":")? expr NL
binder      = IDENT ":" type

proof_decl  = "proof" "{" proof_body "}"
proof_body  = ("done" | proof_case | proof_split | proof_step)*
proof_case  = "case" expr "{" proof_body "}"
proof_split = ("cases" | "induct") IDENT "{" proof_case* "}"
proof_step  = expr NL       # an equality, a lemma application, or ih(value)
```

A proof body is a sequence of steps. `done` closes the current goal. Sibling `case` blocks over boolean guards must cover both outcomes. A `cases` block splits a binder by constructor, and `induct` also makes `ih(value)` available for immediate smaller values. Every reachable branch must close. An equality `a == b` is accepted if the checker can reduce both sides to the same normal form using definitions, previously proven laws, and (when the goal is inductively structured) an induction hypothesis.

## Disambiguation notes

- `IDENT "(" ... ")"` after a primary is a call; `IDENT "{" ... "}"` after an `UPPER_IDENT` is a struct literal. A lowercase identifier followed by `{` is a syntax error E302 (expected `(`).
- `for x in xs { }` vs `for x int: ...` — the presence of `in` disambiguates the range loop from the law binder. Laws do not use `in`.
- `check law` is a contextual two-token declaration header (no static `proof { ... }` block permitted; `E302`). `invariant { expr }` is contextual at the top of a `for` loop body (`E104` elsewhere).
- The three loop forms are distinguished by the token after `for`: `;` separates the 3-clause form, `in` the range form, anything else the condition form. Recursion is not a language feature; the call graph must be acyclic (E106).
- A line ending in a binary operator is a continuation; the formatter and the parser both treat the next line as part of the same expression. This is the one place newlines do not terminate.


Bootstrap conventions used by the parser:

- A function parameter, struct field, or law binder uses `name: Type`. A result type follows the closing parenthesis directly, as in `func f(x: int) int`.
- A hexadecimal token is lexed without committing to `byte` or `int`. Its type is resolved during type checking.
- Comments start with `#` outside strings and end at the newline. A closing brace can terminate the final statement in a block.
- A binding may destructure a return value, as in `value, problem := read()`.
- With `import std/sync`, `sync::channel<T>(capacity)` constructs a channel and `spawn(function, args...)` starts a thread. A channel range loop binds one value per iteration.
