# Error codes

Every diagnostic emitted by the Pleb compiler has a code, a location (`file:line:col`), a primary span, and a suggestion. This is the complete table.

## E3xx — syntax errors

| Code  | Name               | Message                                  | Suggestion                                            |
|-------|--------------------|------------------------------------------|-------------------------------------------------------|
| E301  | unterminated string| string literal lacks closing `"`          | add a closing `"` before the end of the line          |
| E302  | expected token     | `expected } but found +`                  | the missing token is named; check brace balance       |
| E303  | missing keyword    | consolidated into E302 (`expected func`, etc.) | see E302                                              |
| E304  | duplicate field    | field `age` declared twice in `User`      | remove the duplicate                                  |
| E305  | bad number         | `0x` is not a valid hex literal           | use digits after `0x`                                  |
| E306  | ambiguous statement| line could be a `if` or an expression     | wrap the expression in parentheses                     |

Syntax errors stop the compile. No further phases run.

## E0xx — type and ownership errors

| Code  | Name                     | Message                                  | Suggestion                                            |
|-------|--------------------------|------------------------------------------|-------------------------------------------------------|
| E001  | type mismatch            | `expected int, found str`                | convert with `to_int` / `to_str`, or change the type  |
| E002  | unknown name             | `x is not defined`                       | did you mean `xs`? (spelling suggestion)              |
| E003  | missing return           | function `f` has a path that returns no value | add a `return` to that path                     |
| E004  | wrong return arity       | `f` returns 1 value, declared 2          | return `(value, noerr)`                               |
| E005  | ignored error            | result of `read_file` has an unused `err`| check `e != noerr` or propagate                       |
| E006  | missing error            | success path of `f` returns no `err`     | return `noerr`                                        |
| E007  | unknown module           | `import std/xyz` not found               | list available modules                                |
| E008  | unknown field            | `u.agee` is not a field of `User`        | did you mean `age`?                                   |
| E009  | index out of range (static) | `xs[3]` on a 3-element const list     | use a smaller index or `xs.get(3)` which returns `opt`|
| E010  | method not found         | `s.foo()` not a method of `str`          | list methods of `str`                                 |
| E012  | tuple arity              | `p.2` on a 2-tuple                       | tuples have no field 2                                |
| E013  | choice variant           | `circle(1,2)` — `circle` takes 1 field   | `circle(1)`                                           |
| E014  | possibly zero divisor    | `n / d` or `n % d` when `d` may be zero | guard the divisor and handle the zero branch         |
| E030  | borrow of moved value    | `&x` where `x` was moved                 | clone before the move, or reorder                     |
| E031  | double mutable borrow    | two `&mut` borrows of `x` live together  | end one borrow before taking the other                |
| E032  | shared and mutable       | `&x` and `&mut x` live together          | end the shared borrow first                           |
| E033  | borrow escape (store)    | `&x` stored in struct field              | references cannot be stored; pass by value or clone   |
| E034  | borrow escape (return)   | `&x` returned from function              | return `x` (move) or `x.clone()`                      |
| E035  | borrow of temporary      | `&(1 + 2)`                               | bind to a name first                                  |
| E036  | use after move     | consolidated into E038 (`x was moved`)    | see E038                                              |
| E037  | use after close          | send on closed channel                   | check `ch.open()` before send                         |
| E038  | use of moved value       | `x` was moved into `y`                   | `x.clone()` before the move, or reorder               |
| E039  | move out of borrow       | `y := x.name` where `x` is `&User`       | `x.name.clone()` if the type has `clone`              |
| E040  | immutable write    | consolidated into E041 (`cannot write through &`) | see E041                                      |
| E041  | shared write             | `r.name = ...` where `r := &x`           | same as E040                                          |

## E1xx — control-flow errors

| Code  | Name                     | Message                                  | Suggestion                                            |
|-------|--------------------------|------------------------------------------|-------------------------------------------------------|
| E101  | unreachable code         | code after `return` in same block         | remove it                                             |
| E104  | misplaced loop invariant / break outside loop | `break` with no enclosing loop, or `invariant { ... }` outside the top of a `for` loop body | remove it or move `invariant { ... }` immediately after the `for` loop's `{` |
| E105  | missing else in if-expr  | `if` used as expression lacks `else`      | add an `else` branch                                  |
| E106  | recursion detected       | `f` calls itself directly or via a call cycle | the call graph must be acyclic; restructure to remove the cycle |

## E2xx — proof errors

| Code  | Name                     | Message                                  | Suggestion                                            |
|-------|--------------------------|------------------------------------------|-------------------------------------------------------|
| E201  | non-decreasing induction | IH applied to a larger instance           | apply to a smaller measure                            |
| E202  | undefined in proof       | function `f` has no definition           | define `f` or prove it first                          |
| E203  | ill-founded proof        | recursion does not terminate             | use structural recursion                              |
| E204  | open branch              | a case in the proof is not closed        | add a branch or `done`                                |
| E205  | mismatched goal          | proved `a == b`, goal is `a == c`        | adjust the goal or the proof                          |
| E206  | law not applicable       | law's binders do not match the goal      | instantiate differently                               |
| E207  | circular proof           | law A proves law B proves law A          | break the cycle with a base case                      |
| E208  | law over partial func    | static `law` refers to `float`, `map`, or a partial function | keep static `law`s pure, or use `check law` under `pleb test --vm` (`ENFORCED`, not `PROVED`) |
| E209  | law over loop function   | static `law` refers to a function containing a `for` loop | keep static `law`s loop-free, or use `check law` / `invariant { ... }` under `--vm` |

## W1xx — lint warnings

Emitted only when running `pleb check --lint` (see [FMT.md](FMT.md)):

| Code  | Name                           | Message                                                                  | Suggestion                                                      |
|-------|--------------------------------|--------------------------------------------------------------------------|-----------------------------------------------------------------|
| W101  | non-snake local variable       | `local variable xY should be snake_case`                                 | rename using lowercase letters and underscores                  |
| W102  | non-CamelCase type name        | `type name my_type should be CamelCase`                                  | rename to `CamelCase` without underscores                       |
| W103  | non-snake function name        | `function name myFunc should be snake_case`                              | rename using lowercase letters and underscores                  |
| W104  | non-screaming-snake constant   | `const name maxRetries should be SCREAMING_SNAKE`                        | rename using uppercase letters and underscores                  |
| W105  | all-caps acronym in identifier | `identifier HTTPServer contains an all-caps acronym longer than 2 letters` | capitalize only the first letter of the acronym (`HttpServer`) |

## Suggestion quality bar

Every suggestion must be one of:

1. A concrete edit the user can make (a token, a line, a reorder).
2. A pointer to the standard library function that fixes it.
3. A pointer to the relevant section of this guide.

Suggestions that say "consider refactoring" without a concrete step are a bug in the compiler and should be filed.
