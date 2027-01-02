#!/bin/sh
set -eu

script_dir=$(CDPATH="" cd -- "$(dirname -- "$0")" && pwd -P)
. "$script_dir/native-host.sh"
native_host "$#" "${2-}" '<compiler>'

compiler_dir=$(CDPATH="" cd -- "$(dirname -- "$1")" && pwd -P)
compiler="$compiler_dir/$(basename -- "$1")"
test -x "$compiler"
root=$(CDPATH="" cd -- "$(dirname -- "$0")/.." && pwd -P)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/pleb-native.XXXXXXXX")
trap 'rm -rf -- "$scratch"' 0
trap 'exit 1' HUP INT TERM

# The compiler must reject $scratch/NAME.pleb with status 1, no image, no
# output and the given diagnostic code (an extended regular expression).
reject_check() {
    status=0
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/$1.pleb" "$scratch/$1" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -e "$scratch/$1"
    test ! -s "$scratch/out"
    grep -Eq "error $2:" "$scratch/error"
}

if [ "$host" = linux ]; then
cat > "$scratch/group.pleb" <<'PLEB'
import std/io
func run(flag: bool) str {
    x := "old"
    output := "outer"
    if flag {
        x, y := (x.clone() + ":new", "!")
        output = x + y
    }
    return output + "/" + x
}
func main() err {return io::print(run(true) + "|" + run(false))}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/group.pleb" "$scratch/group"
verify_native_image "$scratch/group"
test "$(/usr/bin/env -i PATH= "$scratch/group")" = "old:new!/old|outer/old"
# A break may leave a captured binding moved when nothing after the loop
# reads it. A read after the loop, or a move on a continuing path, is rejected.
cat > "$scratch/break-move.pleb" <<'PLEB'
import std/io
import std/process

func consume(text: str) int { return text.len() }

func measure(value: str) int {
    current := value
    total := 0
    for {
        if current.len() > 100 { break }
        size := consume(current)
        if size > 3 {
            total = size
            break
        }
        current = "x" + "y"
        total = total + 1
        if total > 2 { break }
    }
    return total
}

func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    if args.len() != 1 { return error("expected one argument") }
    return io::print(measure(args[0].clone()).to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/break-move.pleb" "$scratch/break-move"
verify_native_image "$scratch/break-move"
test "$(/usr/bin/env -i PATH= "$scratch/break-move" abcdef)" = "6"
test "$(/usr/bin/env -i PATH= "$scratch/break-move" ab)" = "3"
test "$(/usr/bin/env -i PATH= "$scratch/break-move" "")" = "3"
long=$(printf '%0101d' 0)
test "$(/usr/bin/env -i PATH= "$scratch/break-move" "$long")" = "0"
cat > "$scratch/reject-break-move-use.pleb" <<'PLEB'
import std/io
func measure(value: str) int {
    current := value
    total := 0
    for {
        size := current.len()
        taken := current
        total = taken.len() + size
        break
    }
    return total + current.len()
}
func main() err { return io::print(measure("abc").to_str()) }
PLEB
cat > "$scratch/reject-continue-move.pleb" <<'PLEB'
import std/io
func measure(value: str) int {
    current := value
    total := 0
    for total < 3 {
        taken := current
        total = total + taken.len()
        if total > 1 { break }
    }
    return total
}
func main() err { return io::print(measure("a").to_str()) }
PLEB
cat > "$scratch/reject-outer-loop-move.pleb" <<'PLEB'
import std/io
func measure(value: str) int {
    current := value
    total := 0
    for round := 0; round < 2; round = round + 1 {
        for {
            taken := current
            total = total + taken.len()
            break
        }
    }
    return total
}
func main() err { return io::print(measure("abc").to_str()) }
PLEB
# The seed reports E038 for moves on a continuing loop path.
for name in reject-break-move-use reject-continue-move reject-outer-loop-move; do
    reject_check "$name" 'E03[08]'
done
cat > "$scratch/varied.pleb" <<'PLEB'
import std/io
import std/process
choice Data { text(str), number(int), empty, }
func describe(what: str, text: str) str {
    input := if what == "text" {Data.text(text.clone())} else {
        if what == "number" {Data.number(37)} else {Data.empty}
    }
    return case input {
        text(value) => "got:" + value,
        number(value) => "length:" + value.to_str(),
        empty => "none",
    }
}
func main() err {
    args, issue := process::args()
    if issue != noerr {return issue}
    if args.len() != 2 {return error("expected kind and value")}
    return io::print(describe(args[0].clone(), args[1].clone()))
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/varied.pleb" "$scratch/varied"
verify_native_image "$scratch/varied"
test "$(/usr/bin/env -i PATH= "$scratch/varied" text abc)" = "got:abc"
test "$(/usr/bin/env -i PATH= "$scratch/varied" number abc)" = "length:37"
test "$(/usr/bin/env -i PATH= "$scratch/varied" empty xyz)" = "none"
cat > "$scratch/reject-pattern-short.pleb" <<'PLEB'
choice Payload { both(int, str), empty, }

func main() err {
    value := Payload.both(4, "value")
    answer := case value {
        both(first) => first,
        empty => 0,
    }
    if answer > 0 { return error("unreachable") }
    return noerr
}
PLEB
reject_check reject-pattern-short E013
cat > "$scratch/reject-scope.pleb" <<'PLEB'
import std/io
func main() err {
    if true { inside := 2 }
    return io::print(inside.to_str())
}
PLEB
status=0
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/reject-scope.pleb" "$scratch/reject-scope" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -e "$scratch/reject-scope"
test ! -s "$scratch/out"
grep -Eq "reject-scope.pleb:[0-9]+:[0-9]+: error E002: name inside is not defined" "$scratch/error"
# Each straight-line cursor helper reads its incoming cursor several times.
# Folding twenty of them without shared bindings grows exponentially and
# never finishes; with bindings each step reads the previous cursor's slot.
cat > "$scratch/cursor-chain.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else { "word" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

# Skip at most two spaces, like the parser's trivia helper.
func skip(tokens: &list<Token>, at: int) int {
    first := token_at(tokens, at.clone())
    if first.0 != "space" { return at }
    second := token_at(tokens, at + 1)
    if second.0 == "space" { return at + 2 }
    return at + 1
}

func advance(tokens: &list<Token>, at: int) int {
    start := skip(tokens, at)
    token := token_at(tokens, start.clone())
    if token.0 != "eof" { return start + 1 }
    return start
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    at := 0
    if args.len() == 1 {
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
        at = advance(&tokens, at)
    }
    return io::print(at.to_str() + ":" + token_at(&tokens, at).1)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/cursor-chain.pleb" "$scratch/cursor-chain"
verify_native_image "$scratch/cursor-chain"
printf 'ab  c   d e' > "$scratch/cursor-chain-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input")" = '11:'
printf 'a b c d e f g h i j k l m n o p q r s t u v w' > "$scratch/cursor-chain-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input")" = '39: '
: > "$scratch/cursor-chain-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input")" = '0:'
printf '   x' > "$scratch/cursor-chain-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input")" = '4:'
# The bindings are created inside a guarded arm, so the skipped arm
# reads them as unevaluated operands and must keep the initial cursor.
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input" skip)" = '0: '
printf 'ab  c   d e' > "$scratch/cursor-chain-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-chain" "$scratch/cursor-chain-input" skip)" = '0:a'
# A binding records the signed range of its plan. Here a guarded arm can
# start the cursor below zero, and later increments must still prove their
# bounds and read the same tokens as the seed.
cat > "$scratch/cursor-range.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else { "word" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

# Skip at most two spaces, like the parser's trivia helper.
func skip(tokens: &list<Token>, at: int) int {
    first := token_at(tokens, at.clone())
    if first.0 != "space" { return at }
    second := token_at(tokens, at + 1)
    if second.0 == "space" { return at + 2 }
    return at + 1
}

func advance(tokens: &list<Token>, at: int) int {
    start := skip(tokens, at)
    token := token_at(tokens, start.clone())
    if token.0 != "eof" { return start + 1 }
    return start
}
func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    at := 0
    if args.len() > 1 {
        other := collect(source.clone(), &bytes)
        at = other.len() - 3
    }
    at = advance(&tokens, at)
    at = advance(&tokens, at)
    at = advance(&tokens, at)
    at = advance(&tokens, at)
    return io::print(at.to_str() + ":" + token_at(&tokens, at).1)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/cursor-range.pleb" "$scratch/cursor-range"
verify_native_image "$scratch/cursor-range"
printf 'a b  cd  e' > "$scratch/cursor-range-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input")" = '7: '
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input" other)" = '10:'
printf 'ab' > "$scratch/cursor-range-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input")" = '2:'
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input" other)" = '-1:'
printf '  x  y  z  w' > "$scratch/cursor-range-input"
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input")" = '12:'
test "$(/usr/bin/env -i PATH= "$scratch/cursor-range" "$scratch/cursor-range-input" other)" = '12:'
# A runtime task stack like the compiler's expression parser. The top task
# is read through a checked lookup with a default and then re-pushed, and
# new tasks carry fields of a token that may be the end-of-file default.
# Each pushed record is staged on the path that selects its fields.
cat > "$scratch/expression-tasks.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)
type Task = (str, str, int, int, int)

struct Parser {
    cursor: int,
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func empty_task() Task { return ("", "", 0, 0, 0) }

# A task stack driven by runtime tokens, like the compiler's expression
# parser. The top task is read through a checked lookup and re-pushed,
# and new tasks carry fields of a token that may be the end-of-file default.
func parse(p: &mut Parser, tokens: &list<Token>) (int, err) {
    tasks: list<Task> = [("expr", "", 0, 0, 1)]
    values: list<int>
    for step := 0; step < tokens.len() * 4 + 5; step = step + 1 {
        if tasks.len() == 0 { break }
        top := tasks.get(tasks.len() - 1)
        task := if top.is_some { top.value } else { empty_task() }
        tasks.pop()
        action := task.0.clone()
        if action == "expr" {
            tasks.push(("infix", "", 0, 0, task.4.clone()))
            tasks.push(("primary", "", 0, 0, 0))
        } else if action == "primary" {
            trivia(p, tokens)
            token := take(p, tokens)
            if token.0 == "word" {
                values.push(token.2)
            } else if token.1 == "(" {
                tasks.push(("close", token.1, token.2, token.3, 0))
                tasks.push(("expr", "", 0, 0, 1))
            } else {
                return 0, error("expected a name at %d", token.2)
            }
        } else if action == "infix" {
            trivia(p, tokens)
            token := current(p, tokens)
            if token.1 == "+" {
                take(p, tokens)
                tasks.push(task.clone())
                tasks.push(("sum", token.1, token.2, token.3, task.4.clone()))
                tasks.push(("primary", "", 0, 0, 0))
            }
        } else if action == "sum" {
            right := values[values.len() - 1].clone()
            left := values[values.len() - 2].clone()
            values.pop()
            values.pop()
            values.push(if left < right { task.2.clone() } else { right })
        } else if action == "close" {
            closer, problem := expect(p, tokens, ")")
            if problem != noerr { return 0, problem }
        }
    }
    if values.len() != 0 { return values[values.len() - 1].clone(), noerr }
    return 0, error("expected an expression")
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0}
    result, problem := parse(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(result.to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/expression-tasks.pleb" "$scratch/expression-tasks"
verify_native_image "$scratch/expression-tasks"
for entry in 'a + b|2:5' '(a + (b + c)) + d|14:17' 'a +  b  + c|8:11' '((((a))))|4:9' 'a b|0:2' \
        '  (  a  )  |5:11'; do
    printf '%s' "${entry%|*}" > "$scratch/expression-tasks-input"
    test "$(/usr/bin/env -i PATH= "$scratch/expression-tasks" "$scratch/expression-tasks-input")" = "${entry##*|}"
done
for entry in '|expected a name at 0' '(a + b|expected ) at 0' 'a + +|expected a name at 4'; do
    printf '%s' "${entry%|*}" > "$scratch/expression-tasks-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/expression-tasks" "$scratch/expression-tasks-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${entry##*|}"
done
# A loop status multiplies its progress by zero. Cursor plans that contain
# it must still share runtime slots, or each helper after the nested loop
# repeats the whole cursor plan.
cat > "$scratch/nested-loop-chain.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

struct Parser {
    cursor: int,
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested runtime loop, like the type parser inside a field declaration.
func word_run(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(token.2)
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

# Each field is a name, then a word run only after a colon. Every later
# cursor joins the path that ran the nested loop with the one that did not.
func fields(p: &mut Parser, tokens: &list<Token>) (int, err) {
    totals: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        trivia(p, tokens)
        name := take(p, tokens)
        if name.0 != "word" { break }
        trivia(p, tokens)
        if current(p, tokens).1 == ":" {
            take(p, tokens)
            trivia(p, tokens)
            count, problem := word_run(p, tokens)
            if problem != noerr { return 0, problem }
            totals.push(count)
        }
        trivia(p, tokens)
        separator := take(p, tokens)
        if separator.1 != "," { return 0, error("expected , at %d", separator.2) }
        trivia(p, tokens)
        trivia(p, tokens)
    }
    return totals.len(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-loop-chain.pleb" "$scratch/nested-loop-chain"
verify_native_image "$scratch/nested-loop-chain"
printf '%s' 'a: bcd, e, f: g,' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input")" = '2:16'
printf '%s' 'a, b, c,' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input")" = '0:8'
printf '%s' 'x:  yy ,  z: w ,' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input")" = '2:16'
printf '%s' '' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input")" = '0:0'
printf '%s' 'a: , b,' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected a word at 3'
printf '%s' 'a b' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected , at 2'
printf '%s' 'a: bc' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected , at 0'
printf '%s' 'q:r,s:t,u:v,' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/nested-loop-chain" "$scratch/nested-loop-input")" = '3:12'
# The field loop runs only after the opening brace is found, and each field
# runs a nested loop on only one arm. Shared cursor slots read those loops,
# so each loop runs under its own arm's condition before the slots are read.
cat > "$scratch/optional-nested-loop.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested runtime loop, like the type parser inside a field declaration.
func word_run(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(token.2)
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

# Each field is a name, then a word run after a colon or a bracket, like a
# field type or a variant payload. Every later cursor joins the paths that ran
# the nested loop with the one that did not.
func fields(p: &mut Parser, tokens: &list<Token>, typed: bool) (int, err) {
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return 0, open_error }
    trivia(p, tokens)
    totals: list<int>
    names: map<str, str>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        trivia(p, tokens)
        name := take(p, tokens)
        if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
        if names.get(name.1.clone()).is_some { return 0, error("duplicate %s", name.1) }
        names.put(name.1.clone(), "")
        trivia(p, tokens)
        if typed {
            colon, colon_error := expect(p, tokens, ":")
            if colon_error != noerr { return 0, colon_error }
            trivia(p, tokens)
            count, problem := word_run(p, tokens)
            if problem != noerr { return 0, problem }
            totals.push(count)
        } else if current(p, tokens).1 == "[" {
            take(p, tokens)
            count, problem := word_run(p, tokens)
            if problem != noerr { return 0, problem }
            totals.push(count)
        }
        totals.push(node(p, "member", name, []))
        separator, separator_error := expect(p, tokens, ",")
        if separator_error != noerr { return 0, separator_error }
        trivia(p, tokens)
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if complete { return node(p, "record", ("", "", 0, 0), totals), noerr }
    return 0, error("expected } at %d", p.cursor.clone())
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens, args.len() == 1)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/optional-nested-loop.pleb" "$scratch/optional-nested-loop"
verify_native_image "$scratch/optional-nested-loop"
printf '%s' '{ a: bc, d: e, }' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input")" = '2:3:16'
printf '%s' '{a: b,}' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input")" = '1:2:7'
printf '%s' '{ a b, }' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected : at 4'
printf '%s' '{ a: , }' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected a word at 5'
printf '%s' '{ a: b, c: d,' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected a name at 0'
printf '%s' '' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected { at 0'
printf '%s' 'a: b, }' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected { at 0'
printf '%s' '{ a[bc, d, e[f, }' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" variant)" = '3:4:17'
printf '%s' '{ a[, }' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" variant > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'expected a word at 4'
printf '%s' '{ a, b, }' > "$scratch/nested-loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" variant)" = '2:3:9'
printf '%s' '  { a, a, }' > "$scratch/nested-loop-input"
status=0
/usr/bin/env -i PATH= "$scratch/optional-nested-loop" "$scratch/nested-loop-input" variant > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'duplicate a'

# A declaration loop dispatches on a keyword, and each kind runs a nested
# word loop, one of them only after an optional marker. The test for the
# line terminator reads a shared cursor that reads those loops inside its
# own arms, so the cursor is computed by following its arms and running each
# loop where it is read.
cat > "$scratch/branching-binding.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested runtime loop, like the type parser inside a field declaration.
func word_run(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(token.2)
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

func end_line(p: &mut Parser, tokens: &list<Token>) err {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != ";" { return error("expected ; at %d", token.2) }
    return noerr
}

# One declaration chosen by its keyword, like the parser's declaration
# dispatch. Several kinds run a nested word loop, some only after an
# optional marker, so the cursor that ends the declaration reads each loop
# on a different set of paths.
func declaration(p: &mut Parser, tokens: &list<Token>) (int, err) {
    trivia(p, tokens)
    keyword := take(p, tokens)
    if keyword.1 == "c" {
        trivia(p, tokens)
        left, left_error := word_run(p, tokens)
        if left_error != noerr { return 0, left_error }
        trivia(p, tokens)
        right := 0
        if current(p, tokens).1 == "=" {
            take(p, tokens)
            trivia(p, tokens)
            found, problem := word_run(p, tokens)
            if problem != noerr { return 0, problem }
            right = found
        }
        if left > 1 && right > 1 { return node(p, "pair", keyword, [left, right]), noerr }
        return node(p, "single", keyword, [left]), noerr
    }
    if keyword.1 == "d" {
        trivia(p, tokens)
        marker := current(p, tokens)
        if marker.1 == "!" {
            take(p, tokens)
            trivia(p, tokens)
        }
        found, problem := word_run(p, tokens)
        if problem != noerr { return 0, problem }
        return node(p, "mark", marker, [found]), noerr
    }
    return 0, error("unknown declaration at %d", keyword.2)
}

func declarations(p: &mut Parser, tokens: &list<Token>) (int, err) {
    items: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        trivia(p, tokens)
        if current(p, tokens).0 == "eof" { break }
        item, problem := declaration(p, tokens)
        if problem != noerr { return 0, problem }
        line_error := end_line(p, tokens)
        if line_error != noerr { return 0, line_error }
        items.push(item)
    }
    return items.len(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := declarations(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/branching-binding.pleb" "$scratch/branching-binding"
verify_native_image "$scratch/branching-binding"
for case in 'c ab;c ab=cd;c a = b;|3:3:21' 'd x;d !yz;d  ! w;|3:3:17' 'c abc=de;d z;c q;|3:3:17'; do
    printf '%s' "${case%|*}" > "$scratch/branching-input"
    test "$(/usr/bin/env -i PATH= "$scratch/branching-binding" "$scratch/branching-input")" = "${case#*|}"
done
for case in 'c =;|expected a word at 2' 'c ab=;|expected a word at 5' 'd !;|expected a word at 3' 'e x;|unknown declaration at 0'; do
    printf '%s' "${case%|*}" > "$scratch/branching-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/branching-binding" "$scratch/branching-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# Each field parses into a fresh parser. A second nested word loop starts
# from the first loop's rows with another row pushed, so its captured list
# is a copy of either source with that row appended.
cat > "$scratch/pushed-scan-capture.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word to the caller's rows.
func word_nodes(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(node(p, "word", token, []))
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

# Each field parses into a fresh parser, like the declaration loop: it
# pushes the member row and runs a nested word loop, then pushes a value row
# and runs a second word loop, which starts from the first loop's rows with
# that row appended.
func fields(p: &mut Parser, tokens: &list<Token>) (int, err) {
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return 0, open_error }
    totals: list<int>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        name := take(&mut q, tokens)
        if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
        node(&mut q, "member", name, [])
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return 0, colon_error }
        trivia(&mut q, tokens)
        count, problem := word_nodes(&mut q, tokens)
        if problem != noerr { return 0, problem }
        equals, equals_error := expect(&mut q, tokens, "=")
        if equals_error != noerr { return 0, equals_error }
        node(&mut q, "value", equals, [])
        trivia(&mut q, tokens)
        more, more_error := word_nodes(&mut q, tokens)
        if more_error != noerr { return 0, more_error }
        totals.push(count)
        totals.push(more)
        totals.push(q.nodes.len())
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return 0, separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    # The last field's row count shows what its nested loops appended.
    if complete { return totals[totals.len() - 1].clone(), noerr }
    return 0, error("expected } at %d", p.cursor.clone())
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/pushed-scan-capture.pleb" "$scratch/pushed-scan-capture"
verify_native_image "$scratch/pushed-scan-capture"
for case in '{a: bc = d, e: f = gh,}|5:0:23' '{a: bc=x,}|5:0:10'; do
    printf '%s' "${case%|*}" > "$scratch/capture-input"
    test "$(/usr/bin/env -i PATH= "$scratch/pushed-scan-capture" "$scratch/capture-input")" = "${case#*|}"
done
for case in '{a: b = , }|expected a word at 8' '{a b, }|expected : at 3' '{a: b }|expected = at 6' \
        '{a: b, c: d,|expected = at 5' '{a: bc = d e, f: g = hij k,}|expected , at 11'; do
    printf '%s' "${case%|*}" > "$scratch/capture-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/pushed-scan-capture" "$scratch/capture-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# Each field also pushes a final row after its nested loops, and the caller
# merges the field's rows into its own list, like the declaration loop. The
# merged list is a copy with rows pushed, staged as successive edits.
cat > "$scratch/merged-scan-rows.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word to the caller's rows.
func word_nodes(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(node(p, "word", token, []))
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

# Each field parses into a fresh parser, like the declaration loop: it
# pushes the member row and runs a nested word loop, then pushes a value row
# and runs a second word loop, which starts from the first loop's rows with
# that row appended. A final row follows the loops, and the caller merges
# each field's rows into its own list.
func fields(p: &mut Parser, tokens: &list<Token>) (int, err) {
    rows: list<Node>
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return 0, open_error }
    totals: list<int>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        name := take(&mut q, tokens)
        if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
        node(&mut q, "member", name.clone(), [])
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return 0, colon_error }
        trivia(&mut q, tokens)
        count, problem := word_nodes(&mut q, tokens)
        if problem != noerr { return 0, problem }
        equals, equals_error := expect(&mut q, tokens, "=")
        if equals_error != noerr { return 0, equals_error }
        node(&mut q, "value", equals, [])
        trivia(&mut q, tokens)
        more, more_error := word_nodes(&mut q, tokens)
        if more_error != noerr { return 0, more_error }
        node(&mut q, "field", name, [count, more])
        totals.push(q.nodes.len())
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return 0, separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    # The merged rows show what every field's nested loops appended.
    if complete { return rows.len(), noerr }
    return 0, error("expected } at %d", p.cursor.clone())
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/merged-scan-rows.pleb" "$scratch/merged-scan-rows"
verify_native_image "$scratch/merged-scan-rows"
for case in '{a: bc = d, e: f = gh,}|12:0:23' '{a: bc=x,}|6:0:10' '{a: b = c,}|5:0:11' \
        '{a: bcd = efg, h: i = j, k: l = m,}|19:0:35'; do
    printf '%s' "${case%|*}" > "$scratch/merge-input"
    test "$(/usr/bin/env -i PATH= "$scratch/merged-scan-rows" "$scratch/merge-input")" = "${case#*|}"
done
for case in '{a: b = , }|expected a word at 8' '{a: b = c, d: e = ,}|expected a word at 18' '{a b, }|expected : at 3'; do
    printf '%s' "${case%|*}" > "$scratch/merge-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/merged-scan-rows" "$scratch/merge-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# The declaration dispatch again, but each declaration parses into a fresh
# parser whose rows are merged into the caller's list. A merged list can be
# a literal row, a choice between pushed lists, or a list selected after a
# guard, and the loop test counts rows pushed onto a choice of lists.
cat > "$scratch/merged-declarations.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested runtime loop, like the type parser inside a field declaration.
func word_run(p: &mut Parser, tokens: &list<Token>) (int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(token.2)
    }
    if seen.len() == 0 { return 0, error("expected a word at %d", p.cursor.clone()) }
    return seen.len(), noerr
}

func end_line(p: &mut Parser, tokens: &list<Token>) err {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != ";" { return error("expected ; at %d", token.2) }
    return noerr
}

# One declaration chosen by its keyword, like the parser's declaration
# dispatch. Several kinds run a nested word loop, some only after an
# optional marker, so the cursor that ends the declaration reads each loop
# on a different set of paths.
func declaration(p: &mut Parser, tokens: &list<Token>) (int, err) {
    trivia(p, tokens)
    keyword := take(p, tokens)
    if keyword.1 == "c" {
        trivia(p, tokens)
        left, left_error := word_run(p, tokens)
        if left_error != noerr { return 0, left_error }
        trivia(p, tokens)
        right := 0
        if current(p, tokens).1 == "=" {
            take(p, tokens)
            trivia(p, tokens)
            found, problem := word_run(p, tokens)
            if problem != noerr { return 0, problem }
            right = found
        }
        if left > 1 && right > 1 { return node(p, "pair", keyword, [left, right]), noerr }
        return node(p, "single", keyword, [left]), noerr
    }
    if keyword.1 == "d" {
        trivia(p, tokens)
        marker := current(p, tokens)
        if marker.1 == "!" {
            take(p, tokens)
            trivia(p, tokens)
        }
        found, problem := word_run(p, tokens)
        if problem != noerr { return 0, problem }
        return node(p, "mark", marker, [found]), noerr
    }
    return 0, error("unknown declaration at %d", keyword.2)
}

# Each declaration parses into a fresh parser and its rows are merged into
# the caller's list, like the compiler's declaration loop.
func declarations(p: &mut Parser, tokens: &list<Token>) (int, err) {
    items: list<int>
    rows: list<Node>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        if current(&mut q, tokens).0 == "eof" { break }
        item, problem := declaration(&mut q, tokens)
        if problem != noerr { return 0, problem }
        line_error := end_line(&mut q, tokens)
        if line_error != noerr { return 0, line_error }
        items.push(item)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
    }
    p.nodes = rows
    return items.len(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := declarations(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/merged-declarations.pleb" "$scratch/merged-declarations"
verify_native_image "$scratch/merged-declarations"
for case in 'c ab;c ab=cd;c a = b;|3:3:21' 'd x;d !yz;d  ! w;|3:3:17' 'c ab=cd;d !x;c q;d y;|4:4:21'; do
    printf '%s' "${case%|*}" > "$scratch/declaration-input"
    test "$(/usr/bin/env -i PATH= "$scratch/merged-declarations" "$scratch/declaration-input")" = "${case#*|}"
done
for case in 'c =;|expected a word at 2' 'c ab=;|expected a word at 5' 'd !;|expected a word at 3' 'e x;|unknown declaration at 0'; do
    printf '%s' "${case%|*}" > "$scratch/declaration-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/merged-declarations" "$scratch/declaration-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# A field node's children are the IDs a nested loop collected, or none
# after a bang, followed by two more IDs, like a declaration's parameters
# followed by its result and body. The child array copies the collected
# list and stores the extra IDs after it.
cat > "$scratch/extended-node-children.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word and returns their IDs.
func word_ids(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(node(p, "word", token, []))
    }
    if seen.len() == 0 { return [], error("expected a word at %d", p.cursor.clone()) }
    return seen, noerr
}

# Each field's node has the IDs of its words, or none after a bang, followed
# by the IDs of its name and value rows, like a declaration whose children
# are its parameters followed by its result and body.
func fields(p: &mut Parser, tokens: &list<Token>) (str, err) {
    rows: list<Node>
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return "", open_error }
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        hidden := current(&mut q, tokens).1 == "!"
        if hidden { take(&mut q, tokens) }
        name := take(&mut q, tokens)
        if name.0 != "word" { return "", error("expected a name at %d", name.2) }
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return "", colon_error }
        trivia(&mut q, tokens)
        ids, problem := word_ids(&mut q, tokens)
        if problem != noerr { return "", problem }
        label := node(&mut q, "name", name.clone(), [])
        value := node(&mut q, "value", colon, [])
        none_ids: list<int>
        children := if hidden { none_ids } else { ids }
        children.push(label)
        children.push(value)
        node(&mut q, "field", name, children)
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return "", separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if !complete { return "", error("expected } at %d", p.cursor.clone()) }
    last := rows[rows.len() - 1].4.clone()
    return rows.len().to_str() + "/" + last.len().to_str() + "/" + last[0].to_str() + "/" +
            last[last.len() - 1].to_str(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/extended-node-children.pleb" "$scratch/extended-node-children"
verify_native_image "$scratch/extended-node-children"
for case in '{a: bc, d: ef,}|10/4/0/3:15' '{!a: b,}|4/2/1/2:8' '{a: b, !c: de,}|9/2/2/3:15' \
        '{a: bcd,}|6/5/0/4:9' '{!a: bcdef, !g: h,}|12/2/1/2:19'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/extended-node-children" "$scratch/children-input")" = "${case#*|}"
done
for case in '{a: ,}|expected a word at 4' '{a b,}|expected : at 3' '{a: bc d,}|expected , at 7'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/extended-node-children" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# A field node's children are the IDs of its name and value rows followed
# by the IDs a nested loop collected, or by none after a bang. The child
# array stores the leading IDs and copies the collected list after them.
cat > "$scratch/prefixed-node-children.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word and returns their IDs.
func word_ids(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(node(p, "word", token, []))
    }
    if seen.len() == 0 { return [], error("expected a word at %d", p.cursor.clone()) }
    return seen, noerr
}

# Each field's node has the IDs of its name and value rows followed by the
# IDs of its words, or by none after a bang, like a function whose children
# are its parameters and result followed by its body.
func fields(p: &mut Parser, tokens: &list<Token>) (str, err) {
    rows: list<Node>
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return "", open_error }
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        hidden := current(&mut q, tokens).1 == "!"
        if hidden { take(&mut q, tokens) }
        name := take(&mut q, tokens)
        if name.0 != "word" { return "", error("expected a name at %d", name.2) }
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return "", colon_error }
        trivia(&mut q, tokens)
        ids, problem := word_ids(&mut q, tokens)
        if problem != noerr { return "", problem }
        label := node(&mut q, "name", name.clone(), [])
        value := node(&mut q, "value", colon, [])
        none_ids: list<int>
        words := if hidden { none_ids } else { ids }
        node(&mut q, "field", name, [label, value] + words)
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return "", separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if !complete { return "", error("expected } at %d", p.cursor.clone()) }
    last := rows[rows.len() - 1].4.clone()
    return rows.len().to_str() + "/" + last.len().to_str() + "/" + last[0].to_str() + "/" +
            last[last.len() - 1].to_str(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/prefixed-node-children.pleb" "$scratch/prefixed-node-children"
verify_native_image "$scratch/prefixed-node-children"
for case in '{a: bc, d: ef,}|10/4/2/1:15' '{!a: b,}|4/2/1/2:8' '{a: b, !c: de,}|9/2/2/3:15' \
        '{a: bcd,}|6/5/3/2:9' '{!a: bcdef, !g: h,}|12/2/1/2:19'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/prefixed-node-children" "$scratch/children-input")" = "${case#*|}"
done
for case in '{a: ,}|expected a word at 4' '{a b,}|expected : at 3' '{a: bc d,}|expected , at 7'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/prefixed-node-children" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# A field node shares the children of a group node pushed earlier in the
# same iteration, read back by its ID. The index selects the pushed row.
cat > "$scratch/pushed-row-children.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word and returns their IDs.
func word_ids(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        seen.push(node(p, "word", token, []))
    }
    if seen.len() == 0 { return [], error("expected a word at %d", p.cursor.clone()) }
    return seen, noerr
}

# Each field's words also get a group node. The field's node has the ID of
# its name row after a bang, or else shares the group node's children,
# read back from the row pushed in the same iteration.
func fields(p: &mut Parser, tokens: &list<Token>) (str, err) {
    rows: list<Node>
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return "", open_error }
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        hidden := current(&mut q, tokens).1 == "!"
        if hidden { take(&mut q, tokens) }
        name := take(&mut q, tokens)
        if name.0 != "word" { return "", error("expected a name at %d", name.2) }
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return "", colon_error }
        trivia(&mut q, tokens)
        ids, problem := word_ids(&mut q, tokens)
        if problem != noerr { return "", problem }
        label := node(&mut q, "name", name.clone(), [])
        value := node(&mut q, "value", colon, [])
        group := node(&mut q, "words", name.clone(), ids)
        children: list<int>
        if hidden {
            children.push(label)
        } else if name.1 != "z" {
            children = q.nodes[group - 0].4.clone()
        }
        node(&mut q, "field", name, children)
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return "", separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if !complete { return "", error("expected } at %d", p.cursor.clone()) }
    last := rows[rows.len() - 1].4.clone()
    return rows.len().to_str() + "/" + last.len().to_str() + "/" + last[0].to_str() + "/" +
            last[last.len() - 1].to_str(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/pushed-row-children.pleb" "$scratch/pushed-row-children"
verify_native_image "$scratch/pushed-row-children"
for case in '{a: bc, d: ef,}|12/2/0/1:15' '{!a: b,}|5/1/1/1:8' '{a: b, !c: de,}|11/1/2/2:15' \
        '{a: bcd,}|7/3/0/2:9' '{!a: bcdef, !g: h,}|14/1/1/1:19'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/pushed-row-children" "$scratch/children-input")" = "${case#*|}"
done
for case in '{a: ,}|expected a word at 4' '{a b,}|expected : at 3' '{a: bc d,}|expected , at 7'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/pushed-row-children" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# A field node shares the children of the first word node a nested loop
# pushed. Its ID is known only at run time, so the row is read from the
# node list, and a choice of list under the ID splits the store.
cat > "$scratch/indexed-row-children.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word and returns their IDs.
func word_ids(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { break }
        take(p, tokens)
        at := p.cursor.clone()
        seen.push(node(p, "word", token, [at]))
    }
    if seen.len() == 0 { return [], error("expected a word at %d", p.cursor.clone()) }
    return seen, noerr
}

# Each word node holds the cursor after it. The field's node has the ID of
# its name row after a bang, or else shares the first word node's children,
# read from a row the nested loop pushed at an index known only at run time.
func fields(p: &mut Parser, tokens: &list<Token>) (str, err) {
    rows: list<Node>
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return "", open_error }
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        q := Parser{cursor: p.cursor.clone(), nodes: []}
        trivia(&mut q, tokens)
        hidden := current(&mut q, tokens).1 == "!"
        if hidden { take(&mut q, tokens) }
        name := take(&mut q, tokens)
        if name.0 != "word" { return "", error("expected a name at %d", name.2) }
        colon, colon_error := expect(&mut q, tokens, ":")
        if colon_error != noerr { return "", colon_error }
        trivia(&mut q, tokens)
        ids, problem := word_ids(&mut q, tokens)
        if problem != noerr { return "", problem }
        label := node(&mut q, "name", name.clone(), [])
        value := node(&mut q, "value", colon, [])
        group := node(&mut q, "words", name.clone(), ids.clone())
        children: list<int>
        if hidden {
            children.push(label)
        } else if name.1 != "z" {
            children = q.nodes[ids[0]].4.clone()
        }
        node(&mut q, "field", name, children)
        separator, separator_error := expect(&mut q, tokens, ",")
        if separator_error != noerr { return "", separator_error }
        trivia(&mut q, tokens)
        p.cursor = q.cursor.clone()
        for row in q.nodes { rows.push(row) }
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if !complete { return "", error("expected } at %d", p.cursor.clone()) }
    last := rows[rows.len() - 1].4.clone()
    return rows.len().to_str() + "/" + last.len().to_str() + "/" + last[0].to_str() + "/" +
            last[last.len() - 1].to_str(), noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/indexed-row-children.pleb" "$scratch/indexed-row-children"
verify_native_image "$scratch/indexed-row-children"
for case in '{a: bc, d: ef,}|12/1/12/12:15' '{!a: b,}|5/1/1/1:8' '{a: b, !c: de,}|11/1/2/2:15' \
        '{a: bcd,}|7/1/5/5:9' '{!a: bcdef, !g: h,}|14/1/1/1:19'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/indexed-row-children" "$scratch/children-input")" = "${case#*|}"
done
for case in '{a: ,}|expected a word at 4' '{a b,}|expected : at 3' '{a: bc d,}|expected , at 7'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/indexed-row-children" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# A member shares the children of a word group parsed into a separate
# snapshot and merged afterwards. The member ID and the shared row index
# measure node lists chosen on the group's error paths, so their cursors
# and IDs are bound inside the loop body.
cat > "$scratch/snapshot-member-children.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word, then a group node whose
# children are their IDs, and returns the group's ID, like the type parser.
func word_state(p: Parser, tokens: &list<Token>) (Parser, int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(&mut p, tokens)
        if token.0 != "word" { break }
        take(&mut p, tokens)
        at := p.cursor.clone()
        seen.push(node(&mut p, "word", token, [at]))
    }
    if seen.len() == 0 {
        return Parser{cursor: 0, base: 0, nodes: []}, 0, error("expected a word at %d", p.cursor.clone())
    }
    root := node(&mut p, "group", ("word", "", 0, 0), seen)
    return p, root, noerr
}

# Parse the group into separate rows and publish them only on success.
func word_group(p: &mut Parser, tokens: &list<Token>) (int, err) {
    snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone() + p.nodes.len(), nodes: []}
    parsed, root, problem := word_state(snapshot, tokens)
    if problem != noerr { return 0, problem }
    p.cursor = parsed.cursor
    for row in parsed.nodes { p.nodes.push(row) }
    return root, noerr
}

# Each member's node shares the children of its word group, read back by
# the ID the nested loop returned, or has none without a colon, like an
# enum member with a payload type.
func fields(p: &mut Parser, tokens: &list<Token>) (int, err) {
    opener, open_error := expect(p, tokens, "{")
    if open_error != noerr { return 0, open_error }
    members: list<int>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        trivia(p, tokens)
        name := take(p, tokens)
        if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
        children: list<int>
        if current(p, tokens).1 == ":" {
            take(p, tokens)
            trivia(p, tokens)
            group, problem := word_group(p, tokens)
            if problem != noerr { return 0, problem }
            children = p.nodes[group - p.base.clone()].4.clone()
        }
        members.push(node(p, "member", name, children))
        separator, separator_error := expect(p, tokens, ",")
        if separator_error != noerr { return 0, separator_error }
        trivia(p, tokens)
        if current(p, tokens).1 == "}" {
            take(p, tokens)
            complete = true
            break
        }
    }
    if complete { return node(p, "fields", opener, members), noerr }
    return 0, error("expected } at %d", p.cursor.clone())
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    p := Parser{cursor: 0, base: 0, nodes: []}
    total, problem := fields(&mut p, &tokens)
    if problem != noerr { return problem }
    return io::print(total.to_str() + ":" + p.nodes.len().to_str() + ":" + p.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/snapshot-member-children.pleb" "$scratch/snapshot-member-children"
verify_native_image "$scratch/snapshot-member-children"
for case in '{a: bc, d: ef,}|8:9:15' '{a, b: cd,}|5:6:11' '{a,}|1:2:4' \
        '{a: b, c,}|4:5:10' '{a: bcd,}|5:6:9'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/snapshot-member-children" "$scratch/children-input")" = "${case#*|}"
done
for case in '{!a: b,}|expected a name at 1' '{a: b, !c: de,}|expected a name at 7' '{a: ,}|expected a word at 4' \
        '{a b,}|expected , at 3' '{!a: bc, d: efg,}|expected a name at 1' '{a: bc d,}|expected , at 7' \
        '{!a: bcdef, !g: h,}|expected a name at 1'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/snapshot-member-children" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done

# Each declaration parses into its own arena after the rows already
# published. The loop records declaration IDs that count rows chosen
# through a nested group's error paths, below a pushed closing row.
cat > "$scratch/snapshot-declaration-ids.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word, then a group node whose
# children are their IDs, and returns the group's ID, like the type parser.
func word_state(p: Parser, tokens: &list<Token>) (Parser, int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(&mut p, tokens)
        if token.0 != "word" { break }
        take(&mut p, tokens)
        at := p.cursor.clone()
        seen.push(node(&mut p, "word", token, [at]))
    }
    if seen.len() == 0 {
        return Parser{cursor: 0, base: 0, nodes: []}, 0, error("expected a word at %d", p.cursor.clone())
    }
    root := node(&mut p, "group", ("word", "", 0, 0), seen)
    return p, root, noerr
}

# Parse the group into separate rows and publish them only on success.
func word_group(p: &mut Parser, tokens: &list<Token>) (int, err) {
    snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone() + p.nodes.len(), nodes: []}
    parsed, root, problem := word_state(snapshot, tokens)
    if problem != noerr { return 0, problem }
    p.cursor = parsed.cursor
    for row in parsed.nodes { p.nodes.push(row) }
    return root, noerr
}

# A declaration publishes its rows only after it parses: a name, a colon,
# a word group, then a closing node. Its ID counts the rows chosen through
# the group's error paths, like a parser declaration's root.
func declaration(p: &mut Parser, tokens: &list<Token>) (int, err) {
    trivia(p, tokens)
    name := take(p, tokens)
    if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
    colon, colon_error := expect(p, tokens, ":")
    if colon_error != noerr { return 0, colon_error }
    trivia(p, tokens)
    group, problem := word_group(p, tokens)
    if problem != noerr { return 0, problem }
    node(p, "end", colon, [])
    return node(p, "declaration", name, [group]), noerr
}

# Each declaration parses into its own arena, numbered after the rows
# already published, and the loop records the declaration IDs.
func declarations(tokens: list<Token>) (list<Node>, list<int>, err) {
    cursor := 0
    nodes: list<Node>
    items: list<int>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        if cursor >= tokens.len() {
            complete = true
            break
        }
        p := Parser{cursor: cursor.clone(), base: nodes.len(), nodes: []}
        item, problem := declaration(&mut p, &tokens)
        if problem != noerr { return [], [], problem }
        separator, separator_error := expect(&mut p, &tokens, ";")
        if separator_error != noerr { return [], [], separator_error }
        trivia(&mut p, &tokens)
        items.push(item)
        for row in p.nodes { nodes.push(row) }
        cursor = p.cursor
    }
    if !complete { return [], [], error("declarations did not consume their input") }
    return nodes, items, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    nodes, items, problem := declarations(tokens)
    if problem != noerr { return problem }
    if items.len() == 0 { return io::print("none:" + nodes.len().to_str()) }
    last := items[items.len() - 1].clone()
    return io::print(nodes.len().to_str() + ":" + items.len().to_str() + ":" + items[0].to_str() + ":" +
            last.to_str() + ":" + nodes[last.clone()].4.len().to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/snapshot-declaration-ids.pleb" "$scratch/snapshot-declaration-ids"
verify_native_image "$scratch/snapshot-declaration-ids"
for case in 'a: bc;|5:1:4:4:1' 'a: b;c: d;e: fg;|13:3:3:12:1' 'a: b; c: def;|10:2:3:9:1' \
        ' a:b ;  d: e;|8:2:3:7:1' '|none:0' 'x:  yz;w: v;|9:2:4:8:1'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    test "$(/usr/bin/env -i PATH= "$scratch/snapshot-declaration-ids" "$scratch/children-input")" = "${case#*|}"
done
for case in 'a b;|expected : at 2' 'a: ;|expected a word at 3' 'a: b|expected ; at 0' \
        'a: b;c|expected : at 0'; do
    printf '%s' "${case%|*}" > "$scratch/children-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/snapshot-declaration-ids" "$scratch/children-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done
fi

if [ "$host" = linux ]; then
# Each statement's expression loop appends to a copy of the caller's node
# list, and the statement loop takes the rows that copy added. On an
# expression error the loop returns a fresh parser instead.
cat > "$scratch/nested-list-tail.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        terms.push(node(p, "term", token.clone(), []))
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    return node(p, "sum", ("", "", 0, 0), terms), noerr
}

# An expression, or an assignment of one expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", ("", "", 0, 0), [left]), noerr
}

# Statements separated by semicolons. An error discards the parse state.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "{" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(statement)
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, clauses, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, clauses, problem := header(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    if clauses.len() == 0 { return io::print("none:" + parsed.nodes.len().to_str()) }
    last := clauses[clauses.len() - 1].clone()
    row := parsed.nodes[last.clone()].clone()
    head := parsed.nodes[0].clone()
    return io::print(parsed.nodes.len().to_str() + ":" + clauses.len().to_str() + ":" + last.to_str() + ":" +
            row.0 + ":" + row.1 + ":" + row.4.len().to_str() + ":" + head.0 + head.1 + ":" + parsed.cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-list-tail.pleb" "$scratch/nested-list-tail"
verify_native_image "$scratch/nested-list-tail"
for case in 'a+b;c=d;{|9:2:8:assign:=:2:terma:8' '{|none:0' '|none:0' \
        'a+b+c=d+e+f;g;h=i;{|17:3:16:assign:=:2:terma:18' \
        'a=a+a;b=h+d;c=o+g;d=v+j;e=c+m;f=j+p;g=q+s;h=x+v;i=e+y;j=l+b;k=s+e;l=z+h;m=g+k;n=n+n;o=u+q;p=b+t;q=i+w;r=p+z;s=w+c;t=d+f;{|120:20:119:assign:=:2:terma:120'; do
    printf '%s' "${case%|*}" > "$scratch/tail-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-list-tail" "$scratch/tail-input")" = "${case#*|}"
done
for case in 'a;|expected a term at 0' 'a+;|expected a term at 2' 'a+b+c+d+e;|too many terms at 6' \
        'a b|expected ; at 1' 'a=;|expected a term at 2' 'a=b+c+d+e+f;|too many terms at 8'; do
    printf '%s' "${case%|*}" > "$scratch/tail-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/nested-list-tail" "$scratch/tail-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done
fi

if [ "$host" = linux ]; then
# A loop over each row's children, where the rows come from a list that the
# callee returns empty on its error paths. Each row is looked up in the
# other list, since a lookup in the empty list cannot succeed.
cat > "$scratch/error-path-rows.pleb" <<'PLEB'
import std/fmt
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func expect(p: &mut Parser, tokens: &list<Token>, wanted: str) (Token, err) {
    trivia(p, tokens)
    token := take(p, tokens)
    if token.1 != wanted { return token.clone(), error("expected %s at %d", wanted, token.2) }
    return token, noerr
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value == 0x20 { "space" } else {
            if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Skip at most two spaces, like the parser's trivia helper.
func trivia(p: &mut Parser, tokens: &list<Token>) {
    first := current(p, tokens)
    if first.0 == "space" {
        p.cursor = p.cursor.clone() + 1
        second := current(p, tokens)
        if second.0 == "space" { p.cursor = p.cursor.clone() + 1 }
    }
}

# A nested loop that appends a node per word, then a group node whose
# children are their IDs, and returns the group's ID, like the type parser.
func word_state(p: Parser, tokens: &list<Token>) (Parser, int, err) {
    seen: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(&mut p, tokens)
        if token.0 != "word" { break }
        take(&mut p, tokens)
        at := p.cursor.clone()
        seen.push(node(&mut p, "word", token, [at]))
    }
    if seen.len() == 0 {
        return Parser{cursor: 0, base: 0, nodes: []}, 0, error("expected a word at %d", p.cursor.clone())
    }
    root := node(&mut p, "group", ("word", "", 0, 0), seen)
    return p, root, noerr
}

# Parse the group into separate rows and publish them only on success.
func word_group(p: &mut Parser, tokens: &list<Token>) (int, err) {
    snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone() + p.nodes.len(), nodes: []}
    parsed, root, problem := word_state(snapshot, tokens)
    if problem != noerr { return 0, problem }
    p.cursor = parsed.cursor
    for row in parsed.nodes { p.nodes.push(row) }
    return root, noerr
}

# A declaration publishes its rows only after it parses: a name, a colon,
# a word group, then a closing node. Its ID counts the rows chosen through
# the group's error paths, like a parser declaration's root.
func declaration(p: &mut Parser, tokens: &list<Token>) (int, err) {
    trivia(p, tokens)
    name := take(p, tokens)
    if name.0 != "word" { return 0, error("expected a name at %d", name.2) }
    colon, colon_error := expect(p, tokens, ":")
    if colon_error != noerr { return 0, colon_error }
    trivia(p, tokens)
    group, problem := word_group(p, tokens)
    if problem != noerr { return 0, problem }
    node(p, "end", colon, [])
    return node(p, "declaration", name, [group]), noerr
}

# Each declaration parses into its own arena, numbered after the rows
# already published, and the loop records the declaration IDs.
func declarations(tokens: list<Token>) (list<Node>, list<int>, err) {
    cursor := 0
    nodes: list<Node>
    items: list<int>
    complete := false
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        if cursor >= tokens.len() {
            complete = true
            break
        }
        p := Parser{cursor: cursor.clone(), base: nodes.len(), nodes: []}
        item, problem := declaration(&mut p, &tokens)
        if problem != noerr { return [], [], problem }
        separator, separator_error := expect(&mut p, &tokens, ";")
        if separator_error != noerr { return [], [], separator_error }
        trivia(&mut p, &tokens)
        items.push(item)
        for row in p.nodes { nodes.push(row) }
        cursor = p.cursor
    }
    if !complete { return [], [], error("declarations did not consume their input") }
    return nodes, items, noerr
}

func ids_text(ids: list<int>) str {
    text := "["
    for id, index in ids {
        if index != 0 { text = text + ", " }
        text = text + id.to_str()
    }
    return text + "]"
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    nodes, items, problem := declarations(tokens)
    if problem != noerr { return problem }
    header, header_error := fmt::sprintf("roots %s", ids_text(items))
    if header_error != noerr { return header_error }
    print_error := io::print(header)
    if print_error != noerr { return print_error }
    for item, id in nodes {
        line, format_error := fmt::sprintf("%d %s %d..%d %s %s", id, item.0, item.2, item.3,
                ids_text(item.4.clone()), item.1)
        if format_error != noerr { return format_error }
        write_error := io::print(line)
        if write_error != noerr { return write_error }
    }
    return noerr
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/error-path-rows.pleb" "$scratch/error-path-rows"
verify_native_image "$scratch/error-path-rows"
printf '%s' 'a: bc;' > "$scratch/rows-input"
test "$(/usr/bin/env -i PATH= "$scratch/error-path-rows" "$scratch/rows-input")" = "$(printf '%s\n' 'roots [4]' \
        '0 word 3..4 [4] b' '1 word 4..5 [5] c' '2 group 0..0 [0, 1] ' '3 end 1..2 [] :' '4 declaration 0..1 [2] a')"
printf '%s' 'a: b; c: def;' > "$scratch/rows-input"
test "$(/usr/bin/env -i PATH= "$scratch/error-path-rows" "$scratch/rows-input")" = "$(printf '%s\n' 'roots [3, 9]' \
        '0 word 3..4 [4] b' '1 group 0..0 [0] ' '2 end 1..2 [] :' '3 declaration 0..1 [1] a' '4 word 9..10 [10] d' \
        '5 word 10..11 [11] e' '6 word 11..12 [12] f' '7 group 0..0 [4, 5, 6] ' '8 end 7..8 [] :' \
        '9 declaration 6..7 [7] c')"
printf '' > "$scratch/rows-input"
test "$(/usr/bin/env -i PATH= "$scratch/error-path-rows" "$scratch/rows-input")" = 'roots []'
for case in 'a: ;|expected a word at 3' 'a: b|expected ; at 0'; do
    printf '%s' "${case%|*}" > "$scratch/rows-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/error-path-rows" "$scratch/rows-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done
fi

if [ "$host" = linux ]; then
# A loop parses each header on a snapshot of the parser and takes its node
# list back. A row's ID less the parser base comes from an integer list the
# header loop filled with node IDs, so it is within their range. The header
# returns an empty node list on its error paths.
cat > "$scratch/snapshot-header-rows.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        terms.push(node(p, "term", token.clone(), []))
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    return node(p, "sum", ("", "", 0, 0), terms), noerr
}

# An expression, or an assignment of one expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", ("", "", 0, 0), [left]), noerr
}

# Statements separated by semicolons up to a bar. The header is the first
# statement's children, looked up relative to the parser's base.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "|" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(statement)
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    if clauses.len() == 0 { return Parser{cursor: 0, base: 0, nodes: []}, [], error("empty header at %d", p.cursor.clone()) }
    first := p.nodes[clauses[0].clone() - p.base.clone()].clone()
    return p, first.4, noerr
}

func loop_header(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone(), nodes: p.nodes.clone()}
    parsed, children, problem := header(snapshot, tokens)
    if problem != noerr { return [], problem }
    p.cursor = parsed.cursor
    p.nodes = parsed.nodes
    return children, noerr
}

# Headers separated by bars, each parsed on a snapshot of the parser.
func headers(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    counts: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).0 == "eof" { break }
        children, problem := loop_header(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        counts.push(children.len())
        if current(&mut p, tokens).1 != "|" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected | at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, counts, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, counts, problem := headers(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for count in counts { text = text + ":" + count.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/snapshot-header-rows.pleb" "$scratch/snapshot-header-rows"
verify_native_image "$scratch/snapshot-header-rows"
for case in 'a+b;c=d;|e;||12:12:1:1' 'a=b;|x;y;z;||14:12:2:1' 'a;||3:3:1' '|0:0' \
        'a=b+c;d;e=f;|x+y+z;|a=b+c;d;e=f;|x+y+z;|a=b+c;d;e=f;|x+y+z;|a=b+c;d;e=f;|x+y+z;|a=b+c;d;e=f;|x+y+z;||95:100:2:1:2:1:2:1:2:1:2:1'; do
    printf '%s' "${case%|*}" > "$scratch/header-input"
    test "$(/usr/bin/env -i PATH= "$scratch/snapshot-header-rows" "$scratch/header-input")" = "${case##*|}"
done
for case in '||empty header at 0' 'a;|b;|||empty header at 6' 'a+b||expected ; at 3' \
        'a=b+c+d;e|||expected ; at 9' 'a+b+c+d+e;||too many terms at 6'; do
    printf '%s' "${case%|*}" > "$scratch/header-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/snapshot-header-rows" "$scratch/header-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*|}"
done

# The header helper returns an empty list before a brace, and the caller
# reads its fields by presence. A present field comes from the parsed list.
cat > "$scratch/brace-header-fields.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { if value == 0x20 { "space" } else { "symbol" } }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    values: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        term := node(p, "term", token.clone(), [])
        terms.push(term.clone())
        values.push(term)
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    if terms.len() > 1 { values.push(node(p, "sum", ("", "", 0, 0), terms)) }
    if values.len() != 0 { return values[values.len() - 1].clone(), noerr }
    return 0, error("missing expression")
}

# An expression, or an assignment of one expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", ("", "", 0, 0), [left]), noerr
}

# Statements separated by semicolons up to a bar. The header is the first
# statement's children, looked up relative to the parser's base.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "|" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(statement)
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    if clauses.len() == 0 { return Parser{cursor: 0, base: 0, nodes: []}, [], error("empty header at %d", p.cursor.clone()) }
    first := p.nodes[clauses[0].clone() - p.base.clone()].clone()
    return p, first.4, noerr
}

func trivia(p: &mut Parser, tokens: &list<Token>) {
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(p, tokens).0 != "space" { break }
        take(p, tokens)
    }
}

# An empty header before a brace; otherwise statements on a snapshot.
func loop_header(p: &mut Parser, tokens: &list<Token>) (list<int>, err) {
    first := current(p, tokens)
    if first.1 == "{" { return [], noerr }
    snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone(), nodes: p.nodes.clone()}
    parsed, children, problem := header(snapshot, tokens)
    if problem != noerr { return [], problem }
    p.cursor = parsed.cursor
    p.nodes = parsed.nodes
    return children, noerr
}

# Headers separated by bars, each parsed on a snapshot of the parser.
func headers(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    counts: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        trivia(&mut p, tokens)
        if current(&mut p, tokens).0 == "eof" { break }
        children, problem := loop_header(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        first := children.get(0)
        second := children.get(1)
        if first.is_some { counts.push(first.value) }
        if second.is_some { counts.push(second.value) }
        counts.push(children.len())
        if current(&mut p, tokens).1 == "{" { take(&mut p, tokens) }
        if current(&mut p, tokens).1 != "|" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected | at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, counts, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, counts, problem := headers(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for count in counts { text = text + ":" + count.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/brace-header-fields.pleb" "$scratch/brace-header-fields"
verify_native_image "$scratch/brace-header-fields"
for case in 'a+b;c=d;| {|e;|@9:15:2:1:0:7:1' ' {| a;|@2:7:0:0:1' '{|@0:2:0' '  x=y;|{|  {|@3:13:0:1:2:0:0' \
        'x;y;z;|{| x=y+z;|@11:17:0:1:0:6:9:2' '   @0:3'; do
    printf '%s' "${case%@*}" > "$scratch/header-input"
    test "$(/usr/bin/env -i PATH= "$scratch/brace-header-fields" "$scratch/header-input")" = "${case##*@}"
done
for case in 'a;b|@expected ; at 3' ' {@expected | at 2' 'a=b+c+d+e;|@too many terms at 8'; do
    printf '%s' "${case%@*}" > "$scratch/header-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/brace-header-fields" "$scratch/header-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*@}"
done
# A closing brace slices the pending children from the frame's first child,
# after pushing the block onto a prefix of the list. The window copies that
# prefix range and appends the block's ID. An else-if chain joins the window
# with its alternative block.
cat > "$scratch/block-child-windows.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

type ParseTask = (str, str, int, int, int)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        if value != 0x0a {
            tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        }
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

func task_token(task: ParseTask) Token {
    return ("task", task.1, task.2, task.3)
}

# "i" opens an if header, "{" "}" delimit blocks, "e" after "}" starts an
# else or, before "i", an else-if chain; other words are statements. Blocks close as function_body_state does.
func body(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    frames: list<ParseTask> = [("function-body", "", 0, 0, 0)]
    statements := [0]
    children: list<int>
    completed: list<int>
    for step := 0; step < tokens.len() * 3 + 1; step = step + 1 {
        frame := frames[frames.len() - 1].clone()
        if completed.len() != 0 {
            item := completed[0].clone()
            completed.pop()
            if frame.0 == "else-chain" {
                frames.pop()
                statements.pop()
                alternative := node(&mut p, "block", ("empty", "", 0, 0), [item])
                fields := children.slice(frame.4.clone(), children.len()) + [alternative]
                children = children.slice(0, frame.4.clone())
                completed.push(node(&mut p, "if", task_token(frame), fields))
                continue
            }
            children.push(item)
            continue
        }
        token := current(&mut p, tokens)
        if frames.len() > 48 || token.0 == "eof" {
            return Parser{cursor: 0, base: 0, nodes: []}, [], error("incomplete block at %d", token.2)
        }
        if token.1 == "}" {
            take(&mut p, tokens)
            start := statements[statements.len() - 1].clone()
            frames.pop()
            statements.pop()
            if frame.0 == "function-body" { break }
            block := node(&mut p, "block", token, children.slice(start.clone(), children.len()))
            children = children.slice(0, start)
            children.push(block)
            label := frame.0.clone()
            if label == "if" {
                if current(&mut p, tokens).1 == "e" {
                    take(&mut p, tokens)
                    if current(&mut p, tokens).1 == "i" {
                        frames.push(("else-chain", frame.1, frame.2, frame.3, frame.4))
                        statements.push(children.len())
                        continue
                    }
                    opener := take(&mut p, tokens)
                    if opener.1 != "{" {
                        return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected { at %d", opener.2)
                    }
                    frames.push(("else", frame.1, frame.2, frame.3, frame.4))
                    statements.push(children.len())
                    continue
                }
            }
            kind := if label == "else" { "if" } else { label }
            fields := children.slice(frame.4.clone(), children.len())
            children = children.slice(0, frame.4.clone())
            completed.push(node(&mut p, kind, task_token(frame), fields))
            continue
        }
        if token.1 == "i" {
            take(&mut p, tokens)
            base := children.len()
            condition := take(&mut p, tokens)
            if condition.0 != "word" {
                return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected a condition at %d", condition.2)
            }
            children.push(node(&mut p, "condition", condition, []))
            opener := take(&mut p, tokens)
            if opener.1 != "{" {
                return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected { at %d", opener.2)
            }
            frames.push(("if", token.1, token.2, token.3, base))
            statements.push(children.len())
            continue
        }
        take(&mut p, tokens)
        children.push(node(&mut p, "statement", token, []))
    }
    return p, children, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, roots, problem := body(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for item in parsed.nodes {
        count := item.4.len()
        text = text + " " + item.2.to_str() + "/" + count.to_str()
        if count != 0 { text = text + "<" + item.4[0].to_str() + "," + item.4[count - 1].to_str() + ">" }
    }
    for root in roots { text = text + ":" + root.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/block-child-windows.pleb" "$scratch/block-child-windows"
verify_native_image "$scratch/block-child-windows"
for case in 'a}@1:2 0/0:0' '}@0:1' 'ix{}}@3:5 1/0 3/0 0/2<0,1>:2' 'ix{a}b}@5:7 1/0 3/0 4/1<1,1> 0/2<0,2> 5/0:3:4' \
        'ix{a}e{b}c}@7:11 1/0 3/0 4/1<1,1> 7/0 8/1<3,3> 0/3<0,4> 9/0:5:6' \
        'ix{iy{a}e{}b}}@9:14 1/0 4/0 6/0 7/1<2,2> 10/0 3/3<1,4> 11/0 12/2<5,6> 0/2<0,7>:8' \
        'ix{iy{iz{a}}}e{b}}@12:18 1/0 4/0 7/0 9/0 10/1<3,3> 6/2<2,4> 11/1<5,5> 3/2<1,6> 12/1<7,7> 15/0 16/1<9,9> 0/3<0,10>:11' \
        'ix{a}eiy{b}c}@10:13 1/0 3/0 4/1<1,1> 7/0 9/0 10/1<4,4> 6/2<3,5> 0/1<6,6> 0/3<0,7> 11/0:8:9' \
        'ix{iy{}eiz{a}}b}@12:16 1/0 4/0 6/0 9/0 11/0 12/1<4,4> 8/2<3,5> 0/1<6,6> 3/3<1,7> 13/1<8,8> 0/2<0,9> 14/0:10:11' \
        'ix{}eiy{}e{}}@8:13 1/0 3/0 6/0 8/0 11/0 5/3<2,4> 0/1<5,5> 0/3<0,6>:7'; do
    printf '%s' "${case%@*}" > "$scratch/block-input"
    test "$(/usr/bin/env -i PATH= "$scratch/block-child-windows" "$scratch/block-input")" = "${case##*@}"
done
for case in 'ix{ab@incomplete block at 0' 'ix{a}e}@expected { at 6' 'ix{a}ei@expected a condition at 0'; do
    printf '%s' "${case%@*}" > "$scratch/block-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/block-child-windows" "$scratch/block-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*@}"
done
# The length of a slice of a loop's list checks the slice's range.
cat > "$scratch/list-slice-length.pleb" <<'PLEB'
import std/io
import std/process

# Each byte pushes its value minus '0'. A slice of the stack up to its first
# entry is measured, which fails once the first entry exceeds the stack.
func measure(bytes: &list<byte>) (list<int>, err) {
    stack: list<int>
    lengths: list<int>
    for index := 0; index < bytes.len(); index = index + 1 {
        value := bytes[index.clone()].clone()
        stack.push(if value == 0x30 { 0 } else { if value == 0x31 { 1 } else { if value == 0x32 { 2 } else { 3 } } })
        cut := stack[0].clone()
        lengths.push(stack.slice(0, cut).len())
    }
    return lengths, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    lengths, problem := measure(&bytes)
    if problem != noerr { return problem }
    text := lengths.len().to_str()
    for length in lengths { text = text + ":" + length.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/list-slice-length.pleb" "$scratch/list-slice-length"
verify_native_image "$scratch/list-slice-length"
for case in '@0' '1@1:1' '0123@4:0:0:0:0' '13@2:1:1'; do
    printf '%s' "${case%@*}" > "$scratch/slice-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-slice-length" "$scratch/slice-input")" = "${case##*@}"
done
for input in 2 3111; do
    printf '%s' "$input" > "$scratch/slice-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/list-slice-length" "$scratch/slice-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "list slice is out of range"
done
# A loop reads the kind of the row a call just pushed, while the arena is
# still the pushes on a choice of rows.
cat > "$scratch/pushed-row-member.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { if value == 0x20 { "space" } else { "symbol" } }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    values: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        term := node(p, "term", token.clone(), [])
        terms.push(term.clone())
        values.push(term)
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    if terms.len() > 1 { values.push(node(p, "sum", ("", "", 0, 0), terms)) }
    if values.len() != 0 { return values[values.len() - 1].clone(), noerr }
    return 0, error("missing expression")
}

# A return word, a break word, an expression, or an assignment of one
# expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    token := current(p, tokens)
    if token.1 == "r" {
        take(p, tokens)
        if current(p, tokens).1 == ";" || current(p, tokens).1 == "{" {
            return node(p, "return", token, []), noerr
        }
        value, problem := expression(p, tokens)
        if problem != noerr { return 0, problem }
        return node(p, "return", token, [value]), noerr
    }
    if token.1 == "k" {
        take(p, tokens)
        return node(p, token.1.clone(), token, []), noerr
    }
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", token, [left]), noerr
}

func arena_get(nodes: &list<Node>, id: int) Node {
    return nodes[id].clone()
}

# Assignments separated by semicolons up to a bar. Each statement's kind
# is read back from the arena relative to the parser's base.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "|" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(statement.clone())
        result := arena_get(&p.nodes, statement - p.base.clone())
        if result.0 != "assign" {
            return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected an assignment at %d", p.cursor.clone())
        }
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, clauses, noerr
}

func trivia(p: &mut Parser, tokens: &list<Token>) {
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(p, tokens).0 != "space" { break }
        take(p, tokens)
    }
}

# Headers separated by bars, each parsed on a snapshot of the parser.
func headers(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    counts: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        trivia(&mut p, tokens)
        if current(&mut p, tokens).0 == "eof" { break }
        parsed, children, problem := header(Parser{cursor: p.cursor.clone(), base: p.base.clone(), nodes: p.nodes.clone()}, tokens)
        p.cursor = parsed.cursor
        p.nodes = parsed.nodes
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        first := children.get(0)
        second := children.get(1)
        third := children.get(2)
        if first.is_some { counts.push(first.value) }
        if second.is_some { counts.push(second.value) }
        if third.is_some { counts.push(third.value) }
        counts.push(children.len())
        if current(&mut p, tokens).1 == "{" { take(&mut p, tokens) }
        if current(&mut p, tokens).1 != "|" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected | at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, counts, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, counts, problem := headers(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for count in counts { text = text + ":" + count.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/pushed-row-member.pleb" "$scratch/pushed-row-member"
verify_native_image "$scratch/pushed-row-member"
for case in 'a=b;|@3:5:2:1' 'a=b;c=d+e;|@8:11:2:7:2' 'a=b+c+d;|x=y;|@9:14:5:1:8:1' '|@0:1:0'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    test "$(/usr/bin/env -i PATH= "$scratch/pushed-row-member" "$scratch/row-input")" = "${case##*@}"
done
for case in 'a;|@expected an assignment at 1' 'a=b;r;|@expected an assignment at 5' 'ra;|@expected an assignment at 2' \
        'a+b=c;|k;|@expected an assignment at 8' 'a=b|@expected ; at 3' 'a=b+c+d+e;|@too many terms at 8'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/pushed-row-member" "$scratch/row-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*@}"
done
# A header reads the arena at an index computed from a clause the loop
# pushed. The read may fail, so the shared binding records which failure
# came first and the use site reports it.
cat > "$scratch/checked-binding.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        terms.push(node(p, "term", token.clone(), []))
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    return node(p, "sum", ("", "", 0, 0), terms), noerr
}

# An expression, or an assignment of one expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", ("", "", 0, 0), [left]), noerr
}

# Statements separated by semicolons up to a bar. The header is the first
# statement's children, looked up relative to the parser's base.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "|" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(statement)
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    if clauses.len() == 0 { return Parser{cursor: 0, base: 0, nodes: []}, [], error("empty header at %d", p.cursor.clone()) }
    first := p.nodes[clauses[0].clone() - p.base.clone() + tokens.len() - 7].clone()
    return p, first.4, noerr
}

# Headers separated by bars, each parsed on a snapshot of the parser.
func headers(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    counts: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).0 == "eof" { break }
        snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone(), nodes: p.nodes.clone()}
        parsed, children, problem := header(snapshot, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        p.cursor = parsed.cursor
        p.nodes = parsed.nodes
        counts.push(children.len())
        if current(&mut p, tokens).1 != "|" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected | at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, counts, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, counts, problem := headers(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for count in counts { text = text + ":" + count.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/checked-binding.pleb" "$scratch/checked-binding"
verify_native_image "$scratch/checked-binding"
for case in 'a=b;|@5:5:0' 'a=b;c=d;|@10:9:1' 'a=b+c;|@6:7:2' 'a=b;c=d;e=f;|@15:13:0' '@0:0'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    test "$(/usr/bin/env -i PATH= "$scratch/checked-binding" "$scratch/row-input")" = "${case##*@}"
done
for case in 'a;|@index is negative or out of range' 'x;|@index is negative or out of range' \
        'a=b;|c=d;|@index or key is out of range' 'a+b=c+d;|@index or key is out of range' \
        'a+b;c=d;|e;|@index or key is out of range' '|@empty header at 0' 'a;|b;||@empty header at 6' \
        'a;b@expected ; at 3' 'a+b+c+d+e;|@too many terms at 6' 'a=b; |@expected a term at 4'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/checked-binding" "$scratch/row-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*@}"
done
# The same read with clauses that may hold the extreme integers: the index
# difference saturates instead of overflowing, and stays out of range.
cat > "$scratch/saturating-index.pleb" <<'PLEB'
import std/io
import std/process

type Token = (str, str, int, int)

type Node = (str, str, int, int, list<int>)

struct Parser {
    cursor: int,
    base:   int,
    nodes:  list<Node>,
}

func node(p: &mut Parser, kind: str, token: Token, children: list<int>) int {
    id := p.base.clone() + p.nodes.len()
    p.nodes.push((kind, token.1, token.2, token.3, children))
    return id
}

func collect(source: str, bytes: &list<byte>) list<Token> {
    cursor := 0
    tokens: list<Token>
    for cursor < bytes.len() {
        value := bytes[cursor.clone()].clone()
        kind := if value >= 0x61 && value <= 0x7a { "word" } else { "symbol" }
        tokens.push((kind, source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    return tokens
}

func token_at(tokens: &list<Token>, index: int) Token {
    token := tokens.get(index)
    if token.is_some { return token.value }
    return ("eof", "", 0, 0)
}

func current(p: &mut Parser, tokens: &list<Token>) Token {
    index := p.cursor.clone()
    return token_at(tokens, index)
}

func take(p: &mut Parser, tokens: &list<Token>) Token {
    token := current(p, tokens)
    if token.0 != "eof" { p.cursor = p.cursor.clone() + 1 }
    return token
}

# Words joined by plus signs, appended directly to the caller's arena. Too
# many terms is an error, like the expression nesting limit.
func expression(p: &mut Parser, tokens: &list<Token>) (int, err) {
    terms: list<int>
    for step := 0; step < tokens.len() + 1; step = step + 1 {
        token := current(p, tokens)
        if token.0 != "word" { return 0, error("expected a term at %d", token.2) }
        take(p, tokens)
        terms.push(node(p, "term", token.clone(), []))
        if terms.len() > 3 { return 0, error("too many terms at %d", token.2) }
        if current(p, tokens).1 != "+" { break }
        take(p, tokens)
    }
    return node(p, "sum", ("", "", 0, 0), terms), noerr
}

# An expression, or an assignment of one expression to another.
func simple_statement(p: &mut Parser, tokens: &list<Token>) (int, err) {
    left, left_error := expression(p, tokens)
    if left_error != noerr { return 0, left_error }
    if current(p, tokens).1 == "=" {
        marker := take(p, tokens)
        right, right_error := expression(p, tokens)
        if right_error != noerr { return 0, right_error }
        return node(p, "assign", marker, [left, right]), noerr
    }
    return node(p, "statement", ("", "", 0, 0), [left]), noerr
}

# Statements separated by semicolons up to a bar. The header is the first
# statement's children, looked up relative to the parser's base.
func header(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    clauses: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).1 == "|" { break }
        statement, problem := simple_statement(&mut p, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        clauses.push(if tokens.len() == 9 { -9223372036854775808 } else { if tokens.len() == 3 { 9223372036854775807 } else { statement } })
        if current(&mut p, tokens).1 != ";" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected ; at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    if clauses.len() == 0 { return Parser{cursor: 0, base: 0, nodes: []}, [], error("empty header at %d", p.cursor.clone()) }
    first := p.nodes[clauses[0].clone() - (tokens.len() - 5)].clone()
    return p, first.4, noerr
}

# Headers separated by bars, each parsed on a snapshot of the parser.
func headers(p: Parser, tokens: &list<Token>) (Parser, list<int>, err) {
    counts: list<int>
    for step := 0; step < tokens.len(); step = step + 1 {
        if current(&mut p, tokens).0 == "eof" { break }
        snapshot := Parser{cursor: p.cursor.clone(), base: p.base.clone(), nodes: p.nodes.clone()}
        parsed, children, problem := header(snapshot, tokens)
        if problem != noerr { return Parser{cursor: 0, base: 0, nodes: []}, [], problem }
        p.cursor = parsed.cursor
        p.nodes = parsed.nodes
        counts.push(children.len())
        if current(&mut p, tokens).1 != "|" { return Parser{cursor: 0, base: 0, nodes: []}, [], error("expected | at %d", p.cursor.clone()) }
        take(&mut p, tokens)
    }
    return p, counts, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens := collect(source.clone(), &bytes)
    parsed, counts, problem := headers(Parser{cursor: 0, base: 0, nodes: []}, &tokens)
    if problem != noerr { return problem }
    text := parsed.nodes.len().to_str() + ":" + parsed.cursor.to_str()
    for count in counts { text = text + ":" + count.to_str() }
    return io::print(text)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/saturating-index.pleb" "$scratch/saturating-index"
verify_native_image "$scratch/saturating-index"
for case in 'a=b;|@5:5:2' 'a=b+c;|@6:7:0' 'a=b;c;|@8:7:0'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    test "$(/usr/bin/env -i PATH= "$scratch/saturating-index" "$scratch/row-input")" = "${case##*@}"
done
# These indexes exceed 2^63, so they are big ints. One below 2^64 is still a
# valid index that no list reaches, as in the seed, whose indexes are usizes.
for case in 'a=b;c=d;|@index is negative or out of range' 'a=b;|c=d;|@index is negative or out of range' \
        'a=b+c+d;|@index is negative or out of range' 'a;|@index or key is out of range' \
        'ab;|@expected ; at 1' 'x=y;  |@expected a term at 4'; do
    printf '%s' "${case%@*}" > "$scratch/row-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/saturating-index" "$scratch/row-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case##*@}"
done
fi

# An empty list literal passed to a list method takes the receiver's
# element type, as it does on the right of a comparison.
cat > "$scratch/empty-element-argument.pleb" <<'PLEB'
import std/io

func main() err {
    terms: list<list<int>>
    terms.push([])
    terms.push([3])
    found := terms.contains([])
    exact := terms == [[], [3]]
    return io::print(found.to_str() + ":" + exact.to_str() + ":" + terms.len().to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/empty-element-argument.pleb" "$scratch/empty-element-argument"
verify_native_image "$scratch/empty-element-argument"
test "$(/usr/bin/env -i PATH= "$scratch/empty-element-argument")" = 'true:true:2'

if [ "$host" = linux ]; then
# A callee returns an empty list on each error path, so the caller loops
# over a choice whose count is stored in a binding. The loop is bounded by
# the list the binding counts. The import loop is the parser's.
cat > "$scratch/error-path-list.pleb" <<'PLEB'
import std/fmt
import std/io
import std/process

import lexer

type Token = (str, str, int, int)

func imports(tokens: &list<Token>) ((list<str>, int), err) {
    paths: list<str>
    cursor := 0
    path := ""
    need_word := false
    in_path := false
    for cursor < tokens.len() {
        token := tokens[cursor.clone()].clone()
        if need_word {
            # Word tokens start with an ASCII letter. Uppercase letters
            # sort before "a".
            if token.0 != "word" || token.1 < "a" {
                return ([], 0), error("E302 %d..%d expected an import name", token.2, token.3)
            }
            path = path + token.1
            need_word = false
        } else if in_path {
            if token.1 == "/" {
                path = path + "/"
                need_word = true
            } else {
                if token.0 != "newline" && token.0 != "comment" && token.0 != "eof" {
                    return ([], 0), error("E302 %d..%d expected a newline", token.2, token.3)
                }
                paths.push(path.clone())
                path = ""
                in_path = false
                if token.0 == "eof" { break }
            }
        } else if token.1 == "import" {
            in_path = true
            need_word = true
        } else if token.0 != "newline" && token.0 != "comment" {
            break
        }
        cursor = cursor + 1
    }
    return (paths, cursor), noerr
}

func names_text(names: list<str>) str {
    text := "["
    for name, index in names {
        if index != 0 { text = text + ", " }
        text = text + name
    }
    return text + "]"
}

func program(source: str) (list<str>, int, err) {
    raw, lex_error := lexer::lex(source)
    if lex_error != noerr { return [], 0, lex_error }
    tokens := lexer::compact_trivia(&raw)
    header, import_error := imports(&tokens)
    if import_error != noerr { return [], 0, import_error }
    if header.1 > tokens.len() { return [], 0, error("past the end") }
    return header.0, header.1, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    names, next, problem := program(source)
    if problem != noerr { return problem }
    line, format_error := fmt::sprintf("imports %s next %d", names_text(names), next)
    if format_error != noerr { return format_error }
    return io::print(line)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/error-path-list.pleb" "$scratch/error-path-list" -l "$root/compiler"
verify_native_image "$scratch/error-path-list"
for case in \
    'import std/io\nimport a / b\n\nfunc main() {}\n|imports [std/io, a/b] next 11' \
    '|imports [] next 0' \
    'func main() {}\n|imports [] next 0' \
    'import std/io\n|imports [std/io] next 5' \
    'import a/b/c\nimport d\nimport e/f\n|imports [a/b/c, d, e/f] next 15'
do
    printf "${case%%|*}" > "$scratch/names-input"
    test "$(/usr/bin/env -i PATH= "$scratch/error-path-list" "$scratch/names-input")" = "${case#*|}"
done
# This program keeps its own import parser; only the unterminated string comes
# from the compiler's lexer, which appends the seed's suggestion after ⇒.
for case in \
    'import\n|E302 6..7 expected an import name' \
    'import a b\n|E302 9..10 expected a newline' \
    'import a/\nimport b\n|E302 9..10 expected an import name' \
    '"unterminated\n|E301 0..13 string literal lacks closing quote ⇒ close the string with a double quote' \
    'import Big\n|E302 7..10 expected an import name'
do
    printf "${case%%|*}" > "$scratch/names-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/error-path-list" "$scratch/names-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "${case#*|}"
done
fi

if [ "$host" = linux ]; then
cat > "$scratch/shared-tail.pleb" <<'PLEB'
import std/io
func total(length: int) int {
    result := 0
PLEB
branch=0
while [ "$branch" -lt 16 ]; do
    printf '    if length == %s { result = result + 1 } else { result = result + 2 }\n' "$branch" >> "$scratch/shared-tail.pleb"
    branch=$((branch + 1))
done
cat >> "$scratch/shared-tail.pleb" <<'PLEB'
    return result
}
func main() err {
    text, issue := io::read_file("guard")
    if issue != noerr { return issue }
    n := total(text.len()) - 38
    return io::print((n / 3).to_str() + "|" + (n % 3).to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/shared-tail.pleb" "$scratch/shared-tail"
verify_native_image "$scratch/shared-tail"
(
    cd "$scratch"
    printf x > guard
    test "$(/usr/bin/env -i PATH= ./shared-tail)" = '-2|-1'
    printf 1234567890123456 > guard
    test "$(/usr/bin/env -i PATH= ./shared-tail)" = '-2|0'
)
cat > "$scratch/eager-argument.pleb" <<'PLEB'
import std/io
import std/process
func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    first, issue := io::read_file("first-arg")
    if issue != noerr { return issue }
    length := args[first.len()].len()
    second, later := io::read_file("second-arg")
    if later != noerr { return later }
    return io::print(length.to_str() + "|" + second.len().to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/eager-argument.pleb" "$scratch/eager-argument"
verify_native_image "$scratch/eager-argument"
(
    cd "$scratch"
    printf xxx > first-arg
    status=0
    /usr/bin/env -i PATH= ./eager-argument x y > out 2> error || status=$?
    test "$status" -eq 1
    test ! -s out
    printf 'index or key is out of range\n' | cmp - error
    printf x > first-arg
    printf abc > second-arg
    test "$(/usr/bin/env -i PATH= ./eager-argument x λ)" = '2|3'
)
fi

cat > "$scratch/scan.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    start := args.len() - 2
    return io::print(lexer::digits(&bytes, start).to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/scan.pleb" "$scratch/scan" -l "$root/compiler"
printf '0123α567\n' > "$scratch/input"
test "$(/usr/bin/env -i PATH= "$scratch/scan" "$scratch/input")" = -1
test "$(/usr/bin/env -i PATH= "$scratch/scan" "$scratch/input" start)" = 4
test "$(/usr/bin/env -i PATH= "$scratch/scan" "$scratch/input" 1 2 3 4 5 6 7)" = 9
verify_native_image "$scratch/scan"

cat > "$scratch/conditional-option.pleb" <<'PLEB'
import std/io

func choose(enabled: bool) opt<int> {
    selected := if enabled { opt.some(7) } else { opt.none }
    return selected
}

func main() err {
    yes := choose(true)
    no := choose(false)
    if yes.is_some {
        if !no.is_some { return io::print(yes.value.to_str()) }
    }
    return error("unexpected option value")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/conditional-option.pleb" "$scratch/conditional-option"
verify_native_image "$scratch/conditional-option"
test "$(/usr/bin/env -i "$scratch/conditional-option")" = 7
sed 's/if enabled { opt.some(7) } else { opt.none }/if enabled { opt.none } else { opt.some(7) }/' \
    "$scratch/conditional-option.pleb" > "$scratch/untyped-option.pleb"
reject_check untyped-option E001

cat > "$scratch/guarded-byte.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func count(bytes: &list<byte>, guarded: bool) (int, bool) {
    cursor := 0
    jumped := false
    for cursor < bytes.len() {
        if guarded && lexer::digits(bytes, cursor + 1) < bytes.len() {
            cursor = lexer::digits(bytes, cursor + 1)
            jumped = true
        } else {
            cursor = cursor + 1
        }
    }
    return cursor, jumped
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    cursor, jumped := count(&bytes, args.len() > 1)
    if jumped { return io::print("jump:" + cursor.to_str()) }
    return io::print("step:" + cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-byte.pleb" "$scratch/guarded-byte" -l "$root/compiler"
verify_native_image "$scratch/guarded-byte"
printf 'a123x' > "$scratch/guard-input"
test "$(/usr/bin/env -i PATH= "$scratch/guarded-byte" "$scratch/guard-input")" = step:5
test "$(/usr/bin/env -i PATH= "$scratch/guarded-byte" "$scratch/guard-input" guarded)" = jump:5
printf '1234' > "$scratch/guard-input"
test "$(/usr/bin/env -i PATH= "$scratch/guarded-byte" "$scratch/guard-input" guarded)" = step:4
: > "$scratch/guard-input"
test "$(/usr/bin/env -i PATH= "$scratch/guarded-byte" "$scratch/guard-input")" = step:0
test "$(/usr/bin/env -i PATH= "$scratch/guarded-byte" "$scratch/guard-input" guarded)" = step:0

cat > "$scratch/stride.pleb" <<'PLEB'
import std/io
import std/process

func advance(start: int, limit: int) int {
    cursor := start
    for cursor < limit { cursor = cursor + 3 }
    return cursor
}

func move(start: int, limit: int) (int, int) {
    cursor := start
    weight := 10
    for cursor < limit {
        weight = weight - 2
        cursor = cursor + 3
    }
    return cursor, weight
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    # Starting at the i64 minimum relied on the old backend folding this loop
    # to a closed form; a real loop would take about 3e18 steps.
    wide := advance(-11, source.len())
    offset, weight := move(args.len() - 1, source.len())
    return io::print(offset.to_str() + ":" + weight.to_str() + ":" + wide.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/stride.pleb" "$scratch/stride"
verify_native_image "$scratch/stride"
printf 'abcde' > "$scratch/stride-input"
test "$(/usr/bin/env -i PATH= "$scratch/stride" "$scratch/stride-input")" = '6:6:7'
test "$(/usr/bin/env -i PATH= "$scratch/stride" "$scratch/stride-input" 1 2)" = '5:8:7'
test "$(/usr/bin/env -i PATH= "$scratch/stride" "$scratch/stride-input" 1 2 3 4 5 6 7)" = '7:10:7'

cat > "$scratch/loop-state.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func scan(source: &list<byte>) (int, bool, bool, list<(int, int)>) {
    cursor := 0
    first := false
    second := true
    spans: list<(int, int)>
    for cursor < source.len() {
        value := lexer::at(source, cursor.clone())
        if value == 0x23 { break }
        if value == 0x20 {
            if first { spans.push((cursor.clone(), cursor + 2)) }
            saved := first.clone()
            first = second.clone()
            second = !saved
            cursor = cursor + 2
        } else {
            if second { spans.push((cursor.clone(), cursor + 1)) }
            first = !first
            cursor = lexer::digits(source, cursor + 1)
        }
    }
    return cursor, first, second, spans
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    cursor, first, second, spans := scan(&bytes)
    if args.len() == 2 {
        found := spans.get(1)
        if found.is_some {
            record := found.value
            if record.0 == 1 && record.1 == 3 { return io::print("second span") }
            return error("unexpected span")
        }
        return io::print("missing")
    }
    if args.len() == 3 {
        last := spans.get(source.len() - 1)
        if last.is_some {
            span := last.value
            if span.0 == 8192 && span.1 == 8193 { return io::print("large list") }
        }
        return error("missing final span")
    }
    if first && second { return io::print("TT:" + cursor.to_str()) }
    if first { return io::print("TF:" + cursor.to_str()) }
    if second { return io::print("FT:" + cursor.to_str()) }
    return io::print("FF:" + cursor.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/loop-state.pleb" "$scratch/loop-state" -l "$root/compiler"
verify_native_image "$scratch/loop-state"
: > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input")" = FT:0
printf 'a' > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input")" = TT:1
printf ' a#' > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input")" = TT:2
printf 'a x#' > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input")" = TF:3
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input" inspect)" = 'second span'
printf 'a123#' > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input")" = TT:4
printf ' a#' > "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input" inspect)" = missing
dd if=/dev/zero bs=4096 count=2 2>/dev/null | tr '\000' 'a' > "$scratch/loop-input"
printf 'a' >> "$scratch/loop-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-state" "$scratch/loop-input" inspect tail)" = 'large list'

cat > "$scratch/token-record.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func collect(source: str, bytes: &list<byte>) (list<(str, str, int, int)>, err) {
    cursor := 0
    odd := false
    tokens: list<(str, str, int, int)>
    for cursor < bytes.len() {
        value := lexer::at(bytes, cursor.clone())
        if value == 0x23 { break }
        if value == 0x21 {
            return [], error("bad byte at %d", cursor)
        }
        if value == 0x20 {
            cursor = cursor + 1
            continue
        }
        kind := if odd.clone() { "odd" } else { "even" }
        if value == 0xce {
            text := source.slice(cursor.clone(), cursor + 2)
            tokens.push((kind, text, cursor.clone(), cursor + 2))
            cursor = cursor + 2
        } else {
            start := if odd.clone() { cursor + 1 } else { cursor.clone() }
            text := source.slice(start, cursor + 1)
            tokens.push((kind, text, cursor.clone(), cursor + 1))
            cursor = cursor + 1
        }
        odd = !odd
    }
    tokens.push(("eof", "", cursor.clone(), cursor))
    return tokens, noerr
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    tokens, problem := collect(source.clone(), &bytes)
    if problem != noerr {
        if args.len() == 2 && args[1] == "recover" { return io::print(source) }
        return problem
    }
    found := tokens.get(args.len() - 2)
    if found.is_some {
        token := found.value
        if token.0 == "even" && token.1 == "a" && token.2 == 0 && token.3 == 1 {
            return io::print("first")
        }
        if token.0 != "even" && token.1 == "α" && token.2 == 2 && token.3 == 4 {
            return io::print(source)
        }
        if token.0 == "eof" && token.1 == "" && token.2 == 4 && token.3 == 4 {
            return io::print("eof")
        }
        if token.0 == "odd" && token.1 == "" && token.2 == 1 && token.3 == 2 {
            return io::print("odd empty slice")
        }
        return error("unexpected token")
    }
    return io::print("missing")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/token-record.pleb" "$scratch/token-record" -l "$root/compiler"
verify_native_image "$scratch/token-record"
printf 'a α#' > "$scratch/token-record-input"
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input")" = missing
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" one)" = first
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" one two)" = 'a α#'
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" one two three)" = eof
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" one two three four)" = missing
printf 'ab#' > "$scratch/token-record-input"
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" one two)" = 'odd empty slice'
printf 'a !' > "$scratch/token-record-input"
if /usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" \
        > "$scratch/token-record.stdout" 2> "$scratch/token-record.stderr"; then
    printf 'token loop unexpectedly succeeded on %s\n' "$target" >&2
    exit 1
fi
test ! -s "$scratch/token-record.stdout"
test "$(cat "$scratch/token-record.stderr")" = 'bad byte at 2'
test "$(/usr/bin/env -i PATH= "$scratch/token-record" "$scratch/token-record-input" recover)" = 'a !'

cat > "$scratch/library-args.pleb" <<'PLEB'
import std/io
import std/process

func library_dirs(args: &list<str>, start: int) (list<str>, err) {
    paths: list<str>
    for index := start; index < args.len(); index = index + 2 {
        if index + 1 >= args.len() || args[index] != "-l" {
            return [], error("expected -l followed by a library directory")
        }
        paths.push(args[index + 1].clone())
    }
    return paths, noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    paths, path_error := library_dirs(&args, 1)
    if path_error != noerr { return path_error }
    if paths.len() == 0 { return io::print("none") }
    if paths.len() == 1 {
        if paths[0] == "-l" { return io::print("flag used as path") }
        return io::print(paths[0].clone())
    }
    return io::print(paths[0].clone() + "[" + paths[1].clone() + "]")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/library-args.pleb" "$scratch/library-args"
verify_native_image "$scratch/library-args"
test "$(/usr/bin/env -i PATH= "$scratch/library-args" command)" = none
test "$(/usr/bin/env -i PATH= "$scratch/library-args" command -l '/tmp/my lib α')" = '/tmp/my lib α'
test "$(/usr/bin/env -i PATH= "$scratch/library-args" command -l first -l second)" = 'first[second]'
test "$(/usr/bin/env -i PATH= "$scratch/library-args" command -l '' -l second)" = '[second]'
test "$(/usr/bin/env -i PATH= "$scratch/library-args" command -l -l)" = 'flag used as path'
if /usr/bin/env -i PATH= "$scratch/library-args" command -l \
        > "$scratch/library-args-out" 2> "$scratch/library-args-error"; then
    printf 'library option missing its directory was accepted\n' >&2
    exit 1
fi
test ! -s "$scratch/library-args-out"
test "$(cat "$scratch/library-args-error")" = 'expected -l followed by a library directory'
if /usr/bin/env -i PATH= "$scratch/library-args" command -l first -I second \
        > "$scratch/library-args-out" 2> "$scratch/library-args-error"; then
    printf 'unknown library option was accepted\n' >&2
    exit 1
fi
test ! -s "$scratch/library-args-out"
test "$(cat "$scratch/library-args-error")" = 'expected -l followed by a library directory'

cat > "$scratch/loop-output.pleb" <<'PLEB'
import std/fmt
import std/io
import std/process
import lexer

func collect(source: str, bytes: &list<byte>) list<(str,str,int,int)> {
    cursor := 0
    entries: list<(str,str,int,int)>
    for cursor < bytes.len() {
        value := lexer::at(bytes, cursor.clone())
        if value == 0x23 { break }
        entries.push(("item", source.slice(cursor.clone(), cursor + 1), cursor.clone(), cursor + 1))
        cursor = cursor + 1
    }
    entries.push(("eof", "", cursor.clone(), cursor))
    return entries
}

func scan(entries: list<(str,str,int,int)>) err {
    for token, position in entries {
        if token.1 == "!" { return error("forbidden at %d", position) }
        line, format_error := fmt::sprintf("%s [%s] %d %d", token.0, token.1, token.2, token.3)
        if format_error != noerr { return format_error }
        written := io::print(line)
        if written != noerr { return written }
    }
    return noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    scan_error := scan(collect(source.clone(), &bytes))
    if scan_error != noerr { return scan_error }
    return io::print(source)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/loop-output.pleb" "$scratch/loop-output" -l "$root/compiler"
verify_native_image "$scratch/loop-output"
printf 'ab#' > "$scratch/loop-output-input"
printf 'item [a] 0 1\nitem [b] 1 2\neof [] 2 2\nab#\n' > "$scratch/loop-output-expected"
/usr/bin/env -i PATH= "$scratch/loop-output" "$scratch/loop-output-input" > "$scratch/loop-output-actual"
cmp "$scratch/loop-output-expected" "$scratch/loop-output-actual"
if /usr/bin/env -i PATH= /bin/sh -c 'exec "$1" "$2" >&-' _ "$scratch/loop-output" "$scratch/loop-output-input" \
        2> "$scratch/loop-output-error"; then
    printf 'loop write succeeded with stdout closed\n' >&2
    exit 1
fi
test "$(cat "$scratch/loop-output-error")" = 'could not write output'
printf 'a!#' > "$scratch/loop-output-input"
if /usr/bin/env -i PATH= "$scratch/loop-output" "$scratch/loop-output-input" \
        > "$scratch/loop-output-actual" 2> "$scratch/loop-output-error"; then
    printf 'record iteration accepted a forbidden byte\n' >&2
    exit 1
fi
test "$(cat "$scratch/loop-output-actual")" = 'item [a] 0 1'
test "$(cat "$scratch/loop-output-error")" = 'forbidden at 1'

cat > "$scratch/nonterminal-output.pleb" <<'PLEB'
import std/io

func emit() int {
    problem := io::eprint("inner")
    if problem != noerr { return 1 }
    return 0
}

func main() err {
    emit()
    return noerr
}
PLEB
# The per-function backend runs output inside any helper, as the seed does.
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nonterminal-output.pleb" "$scratch/nonterminal-output"
verify_native_image "$scratch/nonterminal-output"
/usr/bin/env -i PATH= "$scratch/nonterminal-output" > "$scratch/out" 2> "$scratch/nonterminal-output-error"
test ! -s "$scratch/out"
test "$(cat "$scratch/nonterminal-output-error")" = inner

cat > "$scratch/loop-writeback.pleb" <<'PLEB'
import std/io
import std/process

struct Marker {
    marked: bool,
}

func mark(state: &mut Marker) err {
    state.marked = true
    return error("bang")
}

func decode(input: str, state: &mut Marker) (int, err) {
    bytes := input.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        candidate := bytes.get(index.clone())
        if candidate.is_some {
            if candidate.value == 0x21 { return 0, error("bang") }
            if candidate.value == 0x3f {
                state.marked = true
                return 0, error("bang")
            }
            if candidate.value == 0x40 { return 0, mark(state) }
            state.marked = true
        }
    }
    return 0, noerr
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    state := Marker{marked: false}
    count, problem := decode(input, &mut state)
    if problem != noerr {
        if state.marked {
            written := io::print("marked")
            if written != noerr { return written }
        }
        return problem
    }
    if state.marked { return io::print("marked") }
    return io::print("plain")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/loop-writeback.pleb" "$scratch/loop-writeback"
verify_native_image "$scratch/loop-writeback"
: > "$scratch/loop-writeback-input"
test "$(/usr/bin/env -i "$scratch/loop-writeback" "$scratch/loop-writeback-input")" = 'plain'
for contents in '!' 'a!' '?' '@'; do
    printf '%s' "$contents" > "$scratch/loop-writeback-input"
    status=0
    /usr/bin/env -i "$scratch/loop-writeback" "$scratch/loop-writeback-input" \
        > "$scratch/loop-writeback-out" 2> "$scratch/loop-writeback-err" || status=$?
    test "$status" -eq 1
    test "$(cat "$scratch/loop-writeback-err")" = 'bang'
    if [ "$contents" = '!' ]; then
        test ! -s "$scratch/loop-writeback-out"
    else
        test "$(cat "$scratch/loop-writeback-out")" = 'marked'
    fi
done
status=0
/usr/bin/env -i /bin/sh -c 'exec "$1" "$2" >&-' _ "$scratch/loop-writeback" "$scratch/loop-writeback-input" \
    2> "$scratch/loop-writeback-err" || status=$?
test "$status" -eq 1
test "$(cat "$scratch/loop-writeback-err")" = 'could not write output'
: > "$scratch/loop-output-input"
test "$(/usr/bin/env -i PATH= "$scratch/loop-output" "$scratch/loop-output-input")" = 'eof [] 0 0'

cat > "$scratch/quoted.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    if args.len() == 2 {
        offset, comment_error := lexer::comment_end(&bytes, 1)
        if comment_error != noerr { return comment_error }
        return io::print(offset.to_str())
    }
    end, problem := lexer::string_end(&bytes, 0)
    if problem != noerr { return problem }
    return io::print(end.to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/quoted.pleb" "$scratch/quoted" -l "$root/compiler"
verify_native_image "$scratch/quoted"
printf '%s' '"α\"a\\b"' > "$scratch/quote-input"
test "$(/usr/bin/env -i PATH= "$scratch/quoted" "$scratch/quote-input")" = 10
printf '%s' '""' > "$scratch/quote-input"
test "$(/usr/bin/env -i PATH= "$scratch/quoted" "$scratch/quote-input")" = 2
reject_lexeme() {
    expected=$1
    shift
    if /usr/bin/env -i PATH= "$scratch/quoted" "$scratch/quote-input" "$@" > "$scratch/out" 2> "$scratch/error"; then
        printf 'lexer accepted malformed input\n' >&2
        exit 1
    fi
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "$expected"
}
printf '%s' '"bad\q"' > "$scratch/quote-input"
reject_lexeme 'E302 4..5 unsupported string escape ⇒ use \", \\, \n, \r, or \t'
printf '%s' '"bad\' > "$scratch/quote-input"
reject_lexeme 'E302 4..5 unsupported string escape ⇒ use \", \\, \n, \r, or \t'
printf '"line\nclosing quote"' > "$scratch/quote-input"
reject_lexeme 'E301 0..5 string literal lacks closing quote ⇒ close the string with a double quote'
printf '%s' '"unclosed' > "$scratch/quote-input"
reject_lexeme 'E301 0..9 string literal lacks closing quote ⇒ close the string with a double quote'
printf '#α\r\nmore' > "$scratch/quote-input"
test "$(/usr/bin/env -i PATH= "$scratch/quoted" "$scratch/quote-input" comment)" = 3
printf '%s' '#abc' > "$scratch/quote-input"
test "$(/usr/bin/env -i PATH= "$scratch/quoted" "$scratch/quote-input" comment)" = 4
printf '#abc\tbad\n' > "$scratch/quote-input"
reject_lexeme 'E306 4..5 tab where space expected ⇒ replace the tab with spaces' comment

cat > "$scratch/slice.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    pivot := args.len() - 2
    return io::print(source.slice(0, pivot.clone()) + ":" + source.slice(pivot, source.len()))
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/slice.pleb" "$scratch/slice"
verify_native_image "$scratch/slice"
printf 'aαz' > "$scratch/utf8"
test "$(/usr/bin/env -i PATH= "$scratch/slice" "$scratch/utf8" 1)" = ':aαz'
test "$(/usr/bin/env -i PATH= "$scratch/slice" "$scratch/utf8" 1 2)" = 'a:αz'
test "$(/usr/bin/env -i PATH= "$scratch/slice" "$scratch/utf8" 1 2 3 4)" = 'aα:z'
test "$(/usr/bin/env -i PATH= "$scratch/slice" "$scratch/utf8" 1 2 3 4 5)" = 'aαz:'
: > "$scratch/empty"
test "$(/usr/bin/env -i PATH= "$scratch/slice" "$scratch/empty" 1)" = ':'
reject_slice() {
    if /usr/bin/env -i PATH= "$scratch/slice" "$scratch/utf8" "$@" > "$scratch/out" 2> "$scratch/error"; then
        printf 'file slice accepted an invalid UTF-8 byte range\n' >&2
        exit 1
    fi
    test ! -s "$scratch/out"
    test -s "$scratch/error"
}
reject_slice
reject_slice 1 2 3
reject_slice 1 2 3 4 5 6

cat > "$scratch/classify.pleb" <<'PLEB'
import std/io
import std/process

const keywords = ["import", "func", "return"]

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    word := source.slice(0, source.len() - 1)
    if keywords.clone().contains(word.clone()) { return io::print("keyword") }
    if "α" == word { return io::print("alpha") }
    if "()".contains(word.clone()) && word != "" { return io::print("punctuation") }
    if word != "" { return io::print("word") }
    if "".contains(word) { return io::print("empty") }
    return error("empty string did not contain itself")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/classify.pleb" "$scratch/classify"
verify_native_image "$scratch/classify"
for word in import func return; do
    printf '%s\n' "$word" > "$scratch/token"
    test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = keyword
done
printf 'α\n' > "$scratch/token"
test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = alpha
printf 'impart\n' > "$scratch/token"
test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = word
for word in '(' ')' '()'; do
    printf '%s\n' "$word" > "$scratch/token"
    test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = punctuation
done
printf ')(\n' > "$scratch/token"
test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = word
printf '\n' > "$scratch/token"
test "$(/usr/bin/env -i PATH= "$scratch/classify" "$scratch/token")" = empty
printf 'α' > "$scratch/token"
if /usr/bin/env -i PATH= "$scratch/classify" "$scratch/token" > "$scratch/out" 2> "$scratch/error"; then
    printf 'token comparison accepted an invalid UTF-8 byte range\n' >&2
    exit 1
fi
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'

cat > "$scratch/install.pleb" <<'PLEB'
import std/io
import std/process

func item(input: &list<byte>, cursor: int) byte {
    value := input.get(cursor)
    if value.is_some { return value.value }
    return 0x00
}

func collect(input: &list<byte>) list<byte> {
    output: list<byte>
    cursor := 0
    for cursor < input.len() {
        value := item(input, cursor.clone())
        if value == 0x23 { break }
        if value == 0x5f { output.push(0xff) }
        else if value != 0x20 { output.push(value) }
        cursor = cursor + 1
    }
    return output
}

func collect_spans(input: &list<byte>) list<(int, int)> {
    spans: list<(int, int)>
    cursor := 0
    for cursor < input.len() {
        value := item(input, cursor.clone())
        if value == 0x23 { break }
        if value == 0x5f { spans.push((cursor.clone(), cursor + 1)) }
        else if value == 0x3f { spans.push((-1, cursor + 1)) }
        cursor = cursor + 1
    }
    return spans
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() >= 2 {
        input, read_error := io::read_file(args[0].clone())
        if read_error != noerr { return read_error }
        if args[1] == "inspect" {
            bytes := input.bytes()
            vector := collect(&bytes)
            found := vector.get(args.len() - 4)
            if found.is_some {
                if 0x7f < found.value { return io::print(input) }
                return io::print("other")
            }
            return io::print("missing")
        }
        if args[1] == "spans" || args[1] == "span-tail" {
            bytes := input.bytes()
            spans := collect_spans(&bytes)
            index := args.len() - 4
            if args[1] == "span-tail" { index = input.len() - 1 }
            found := spans.get(index)
            if found.is_some {
                record := found.value
                if record.0 == 1 && record.1 == 2 { return io::print("first") }
                if record.0 == -1 && record.1 == 3 { return io::print("second") }
                if record.0 == 4 && record.1 == 5 { return io::print(input) }
                if record.0 == 8192 && record.1 == 8193 { return io::print("large") }
                return error("wrong span")
            }
            return io::print("missing")
        }
        if args.len() == 3 {
            prefix: list<byte> = [0xff, 0x00]
            payload := prefix + input.bytes() + input.bytes()
            payload.push(0x0a)
            return io::create_executable(args[1].clone() + ".wrapped", payload)
        }
        if args.len() == 4 {
            bytes := input.bytes()
            return io::create_executable(args[1].clone(), collect(&bytes))
        }
        return io::create_executable(args[1].clone(), input.bytes())
    }
    return io::create_executable(args[0].clone(), [0x00, 0xff, 0x41, 0x0a])
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/install.pleb" "$scratch/install"
verify_native_image "$scratch/install"
# As in the seed, the umask applies to the new file and only the owner's
# execute bit is added, so reading it back needs the owner's read bit.
(umask 0777; /usr/bin/env -i PATH= "$scratch/install" "$scratch/image")
test -x "$scratch/image"
chmod u+r "$scratch/image"
printf '\000\377\101\012' > "$scratch/want"
cmp "$scratch/want" "$scratch/image"
if /usr/bin/env -i PATH= "$scratch/install" "$scratch/image" 2> "$scratch/error"; then
    printf 'installer accepted an existing output path\n' >&2
    exit 1
fi
test "$(cat "$scratch/error")" = 'File exists (os error 17)'
cmp "$scratch/want" "$scratch/image"
status=0
/usr/bin/env -i PATH= "$scratch/install" "$scratch/missing/image" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test "$(cat "$scratch/error")" = 'No such file or directory (os error 2)'
test ! -e "$scratch/missing/image"

if [ "$host" = linux ]; then
    mkdir -p "$scratch/search-app" "$scratch/search-first/item" "$scratch/search-later"
    cat >"$scratch/search-app/main.pleb" <<'PLEB'
import std/io
import item
func main() err { return io::print(item::value()) }
PLEB
    printf 'func value() str { return "later" }\n' >"$scratch/search-later/item.pleb"
    ln -s item.pleb "$scratch/search-first/item.pleb"
    ln -s lib.pleb "$scratch/search-first/item/lib.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/search-app/main.pleb" "$scratch/search-selected" -l "$scratch/search-first" -l "$scratch/search-later"
    test "$(/usr/bin/env -i "$scratch/search-selected")" = later
    rm -- "$scratch/search-first/item/lib.pleb"
    printf 'func value() str { return "fallback" }\n' >"$scratch/search-first/item/lib.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/search-app/main.pleb" "$scratch/search-fallback" -l "$scratch/search-first" -l "$scratch/search-later"
    test "$(/usr/bin/env -i "$scratch/search-fallback")" = fallback

    (
        cat > "$scratch/returned-text.pleb" <<'PLEB'
import std/io
import std/process
func first(args: &list<str>) (str, err) {
    for i := 0; i < args.len(); i = i + 1 {
        text := args[i.clone()].clone()
        if text == "skip" {continue}
        if text == "err" {return "", error("rejected")}
        if text == "cut" {return args[i+1].slice(0,1), noerr}
        return "value:" + text, noerr
    }
    return "none", noerr
}
func main() err {
    args, issue := process::args()
    if issue != noerr {return issue}
    value, problem := first(&args)
    if problem != noerr {return problem}
    return io::print(value)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/returned-text.pleb" "$scratch/returned-text"
        test "$(/usr/bin/env -i "$scratch/returned-text" skip hello)" = value:hello
        test "$(/usr/bin/env -i "$scratch/returned-text" skip skip)" = none
        for failure in missing boundary; do
            if [ "$failure" = missing ]; then
                set -- cut
                message='index or key is out of range'
            else
                set -- cut λ
                message='string slice is outside UTF-8 boundaries'
            fi
            status=0
            /usr/bin/env -i "$scratch/returned-text" "$@" >"$scratch/return.out" 2>"$scratch/return.err" || status=$?
            test "$status" = 1
            test ! -s "$scratch/return.out"
            printf '%s\n' "$message" | cmp - "$scratch/return.err"
        done
    )

    (
        mkdir -p "$scratch/output-safety/lib"
        cd "$scratch/output-safety"
        printf 'import lib/start\nfunc main() err { return start::okay() }\n' > main.pleb
        printf 'import common\nfunc okay() err { return common::result() }\n' > lib/start.pleb
        printf 'func result() err { return noerr }\n' > lib/common.pleb
        ln -s lib/common.pleb symbolic-alias
        ln -s main.pleb entry-alias
        ln lib/common.pleb hard-alias
        sha256sum main.pleb lib/start.pleb lib/common.pleb > sources.sha256

        /usr/bin/env -i PATH= "$compiler" "$target" main.pleb app
        verify_native_image app
        /usr/bin/env -i PATH= ./app
        for output in ./main.pleb lib/start.pleb lib/../lib/common.pleb symbolic-alias entry-alias hard-alias; do
            status=0
            /usr/bin/env -i PATH= "$compiler" "$target" main.pleb "$output" > stdout 2> stderr || status=$?
            if [ "$status" -ne 1 ] || [ -s stdout ] || [ ! -s stderr ]; then
                printf 'unexpected compiler result for protected output path %s (status %s)\n' "$output" "$status" >&2
                exit 1
            fi
            if [ "$output" != hard-alias ]; then
                grep -Fq 'would replace source file' stderr
            fi
            sha256sum --status -c sources.sha256
        done
        test -L symbolic-alias
        test -L entry-alias
        test hard-alias -ef lib/common.pleb
    )
fi
if [ "$host" = linux ]; then
    cat > "$scratch/reference-record.pleb" <<'PLEB'
struct Escape { reference: &int, }
func main() err { return noerr }
PLEB
    cat > "$scratch/reference-choice.pleb" <<'PLEB'
type Borrowed = &int
choice Escape { some_value(list<Borrowed>), }
func main() err { return noerr }
PLEB
    cat > "$scratch/reference-parameter.pleb" <<'PLEB'
type Borrowed = &int
func escape(value: &mut list<Borrowed>) {}
func main() err { return noerr }
PLEB
    cat > "$scratch/reference-return.pleb" <<'PLEB'
type Borrowed = &int
func escape(value: Borrowed) opt<Borrowed> { return opt.some(value) }
func main() err { return noerr }
PLEB
    for kind in record choice parameter return; do
        file="$scratch/reference-$kind"
        status=0
        /usr/bin/env -i PATH= "$compiler" "$target" "$file.pleb" "$file" > "$scratch/out" 2> "$scratch/error" || status=$?
        code=E033
        if [ "$kind" = return ]; then code=E034; fi
        if [ "$status" -ne 1 ] || [ -e "$file" ] || [ -s "$scratch/out" ] || ! grep -q "$code" "$scratch/error"; then
            printf 'expected %s for reference in %s (status %s)\n' "$code" "$kind" "$status" >&2
            cat "$scratch/error" >&2
            exit 1
        fi
    done
    cat > "$scratch/reference-valid.pleb" <<'PLEB'
type Borrowed = &int
struct Callbacks { callback: func(&int) int, }
func visit(value: Borrowed) {}
func main() err {
    value := 3
    visit(&value)
    return noerr
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/reference-valid.pleb" "$scratch/reference-valid"
    verify_native_image "$scratch/reference-valid"
    /usr/bin/env -i PATH= "$scratch/reference-valid"
fi
if [ "$host" = linux ]; then
    (
        mkdir "$scratch/return-diagnostics"
        cd "$scratch/return-diagnostics"
        require_diagnostic() {
            printf '%b\n' "$3" > "$1.pleb"
            if [ "$1" != main-signature ]; then
                printf 'func main() err { return noerr }\n' >> "$1.pleb"
            fi
            status=0
            /usr/bin/env -i PATH= "$compiler" "$target" "$1.pleb" "$1" > out 2> error || status=$?
            if [ "$status" -ne 1 ] || [ -e "$1" ] || [ -s out ] || ! grep -q "$2" error; then
                printf 'expected %s for %s (status %s)\n' "$2" "$1" "$status" >&2
                cat error >&2
                exit 1
            fi
        }
        require_diagnostic no-return E006 'func f() err {}'
        require_diagnostic empty-return E006 'func f() err { return }'
        require_diagnostic invalid-return E006 'func f() err { return 42 }'
        require_diagnostic missing-error E006 'func f() (int, bool, err) { return 1, true }'
        require_diagnostic err-first E006 'func f() (err, int) { return noerr, 1 }'
        require_diagnostic main-signature E006 'func main(arg: int) err { return noerr }'
        require_diagnostic missing-else E105 'func f() int { return if true { 1 } }'
        require_diagnostic arity E004 'func f() (int, bool) { return 1, true, false }'
        require_diagnostic non-fallible E003 'func f() int {}'

        cat > pair.pleb <<'PLEB'
func f(flag: bool) (int, err) {
    if flag { return 3, error("failed") }
    return 7, noerr
}

func main() err {
    value, problem := f(false)
    if problem != noerr { return problem }
    if value != 7 { return error("incorrect payload") }
    return noerr
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" pair.pleb pair
        verify_native_image pair
        /usr/bin/env -i PATH= ./pair
    )
fi
dd if=/dev/zero of="$scratch/payload" bs=4096 count=3 2>/dev/null
printf 'native payload\n' >> "$scratch/payload"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/payload" "$scratch/copy"
test -x "$scratch/copy"
cmp "$scratch/payload" "$scratch/copy"
: > "$scratch/empty-payload"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/empty-payload" "$scratch/empty-copy"
test -x "$scratch/empty-copy"
cmp "$scratch/empty-payload" "$scratch/empty-copy"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/payload" "$scratch/assembled" wrap
test -x "$scratch/assembled.wrapped"
{
    printf '\377\000'
    cat "$scratch/payload" "$scratch/payload"
    printf '\n'
} > "$scratch/want"
cmp "$scratch/want" "$scratch/assembled.wrapped"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/empty-payload" "$scratch/empty-assembled" wrap
test -x "$scratch/empty-assembled.wrapped"
printf '\377\000\012' > "$scratch/want"
cmp "$scratch/want" "$scratch/empty-assembled.wrapped"
dd if=/dev/zero of="$scratch/vector-input" bs=4096 count=3 2>/dev/null
cp "$scratch/vector-input" "$scratch/want"
printf 'α _x#ignored' >> "$scratch/vector-input"
printf 'α\377x' >> "$scratch/want"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/vector-input" "$scratch/vector" scan bytes
test -x "$scratch/vector"
cmp "$scratch/want" "$scratch/vector"
/usr/bin/env -i PATH= "$scratch/install" "$scratch/empty-payload" "$scratch/empty-vector" scan bytes
test -x "$scratch/empty-vector"
test ! -s "$scratch/empty-vector"
printf ' _X#tail' > "$scratch/vector-probe"
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/vector-probe" inspect)" = missing
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/vector-probe" inspect 1 2)" = ' _X#tail'
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/vector-probe" inspect 1 2 3)" = other
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/vector-probe" inspect 1 2 3 4)" = missing
printf '%s' 'a_? _#_ignored' > "$scratch/span-probe"
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" spans)" = missing
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" spans 1 2)" = first
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" spans 1 2 3)" = second
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" spans 1 2 3 4)" = 'a_? _#_ignored'
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" spans 1 2 3 4 5)" = missing
dd if=/dev/zero bs=4096 count=2 2>/dev/null | tr '\000' '_' > "$scratch/large-spans"
printf '_' >> "$scratch/large-spans"
test "$(/usr/bin/env -i PATH= "$scratch/install" "$scratch/large-spans" span-tail)" = large
invalid=$(printf '\377')
if /usr/bin/env -i PATH= "$scratch/install" "$scratch/span-probe" "$invalid" > "$scratch/out" 2> "$scratch/error"; then
    printf 'compiler runtime accepted an invalid UTF-8 argument\n' >&2
    exit 1
fi
test "$(cat "$scratch/error")" = 'argument is not valid UTF-8'
cat > "$scratch/record-state.pleb" <<'PLEB'
import std/io
import std/process
import lexer

struct ScanState {
    cursor: int,
    found: list<int>,
}

func positions(bytes: &list<byte>) list<int> {
    state := ScanState{cursor: 0, found: []}
    for state.cursor < bytes.len() {
        current := state.cursor.clone()
        if lexer::at(bytes, current.clone()) == 0x23 { state.found.push(current.clone() - 4) }
        state.cursor = current + 1
    }
    return state.found
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    offsets := positions(&bytes)
    result := offsets.get(1)
    if result.is_some {
        if result.value < 0 { return io::print(result.value.to_str()) }
        return io::print("nonnegative")
    }
    return io::print("missing")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-state.pleb" "$scratch/record-state" -l "$root/compiler"
verify_native_image "$scratch/record-state"
printf '%s' '#a#' > "$scratch/record-input"
test "$(/usr/bin/env -i PATH= "$scratch/record-state" "$scratch/record-input")" = '-2'
printf '%s' 'ab#cd#' > "$scratch/record-input"
test "$(/usr/bin/env -i PATH= "$scratch/record-state" "$scratch/record-input")" = nonnegative
printf '%s' 'a#' > "$scratch/record-input"
test "$(/usr/bin/env -i PATH= "$scratch/record-state" "$scratch/record-input")" = missing

cat > "$scratch/record-string-order.pleb" <<'PLEB'
import std/io
import std/process

func populate(source: str) list<(str, str, int, int)> {
    bytes := source.bytes()
    cursor := 0
    rows: list<(str, str, int, int)>
    for cursor < bytes.len() {
        if cursor == 0 {
            rows.push((source.slice(0, bytes.len()), source.slice(0, bytes.len()), 0, bytes.len()))
        }
        cursor = cursor + 1
    }
    rows.push(("", "", 0, 0))
    return rows
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    rows := populate(source)
    candidate := rows.get(args.len() - 1)
    if candidate.is_some {
        text := candidate.value
        if "az" > text.0 && text.1 <= "az" { return io::print("less") }
        if text.0 > "az" && "az" < text.1 { return io::print("greater") }
        if text.0 >= "az" && "az" <= text.1 { return io::print("equal") }
        return error("inconsistent comparison")
    }
    return io::print("missing")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-string-order.pleb" "$scratch/record-string-order"
verify_native_image "$scratch/record-string-order"
printf '%s' 'az' > "$scratch/order-input"
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input")" = equal
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input" next)" = less
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input" next again)" = missing
printf '%s' 'a' > "$scratch/order-input"
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input")" = less
printf 'az\000' > "$scratch/order-input"
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input")" = greater
printf '%s' 'λ' > "$scratch/order-input"
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input")" = greater
: > "$scratch/order-input"
test "$(/usr/bin/env -i "$scratch/record-string-order" "$scratch/order-input")" = less

if [ "$host" = linux ]; then
    cat > "$scratch/repeated-entry-guard.pleb" <<'PLEB'
import std/io
import std/process

func sum(a: int, b: int) int {
    return a + b + a + b + a + b + a + b
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    a := if args.len() < 2 { 2 } else { 5 }
    b := if args.len() == 0 { 7 } else { 11 }
    return io::print(sum(a, b).to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/repeated-entry-guard.pleb" "$scratch/repeated-entry-guard"
    verify_native_image "$scratch/repeated-entry-guard"
    test "$(/usr/bin/env -i "$scratch/repeated-entry-guard")" = 36
    test "$(/usr/bin/env -i "$scratch/repeated-entry-guard" a)" = 52
    test "$(/usr/bin/env -i "$scratch/repeated-entry-guard" a b)" = 64

    cat > "$scratch/entry-slice.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() == 0 { return error("missing path") }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    text := if args.len() == 1 { source.slice(0, 1) } else { "safe" }
    other := if args.len() > 2 { "!" } else { "." }
    return io::print(text.clone() + other.clone() + text + other)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/entry-slice.pleb" "$scratch/entry-slice"
    verify_native_image "$scratch/entry-slice"
    printf 'λ' > "$scratch/entry-slice-input"
    status=0
    /usr/bin/env -i "$scratch/entry-slice" "$scratch/entry-slice-input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"
    test "$(/usr/bin/env -i "$scratch/entry-slice" "$scratch/entry-slice-input" skip)" = 'safe.safe.'

    cat > "$scratch/argv-suffix.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args[0].ends_with("λ") { return io::print("yes") }
    return io::print("no")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/argv-suffix.pleb" "$scratch/argv-suffix"
    verify_native_image "$scratch/argv-suffix"
    test "$(/usr/bin/env -i "$scratch/argv-suffix" aλ)" = yes
    test "$(/usr/bin/env -i "$scratch/argv-suffix" λa)" = no
    test "$(/usr/bin/env -i "$scratch/argv-suffix" '')" = no
    status=0
    /usr/bin/env -i "$scratch/argv-suffix" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"

    cat > "$scratch/canonical-fallback.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    first, first_error := io::canonical_file(args[0].clone())
    if first_error != noerr { return first_error }
    if first.is_some { return io::print(first.value) }
    second, second_error := io::canonical_file(args[1].clone())
    if second_error != noerr { return second_error }
    if second.is_some { return io::print(second.value) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/canonical-fallback.pleb" "$scratch/canonical-fallback"
    verify_native_image "$scratch/canonical-fallback"
    ln -s lookup-cycle "$scratch/lookup-cycle"
    test "$(/usr/bin/env -i "$scratch/canonical-fallback" "$scratch/argv-suffix.pleb" "$scratch/lookup-cycle")" = "$scratch/argv-suffix.pleb"
    test "$(/usr/bin/env -i "$scratch/canonical-fallback" "$scratch/unused-first" "$scratch/argv-suffix.pleb")" = "$scratch/argv-suffix.pleb"
    test "$(/usr/bin/env -i "$scratch/canonical-fallback" "$scratch/unused-first" "$scratch/unused-second")" = missing
    for first in lookup-cycle unused-first; do
        status=0
        /usr/bin/env -i "$scratch/canonical-fallback" "$scratch/$first" "$scratch/lookup-cycle" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'Too many levels of symbolic links (os error 40)\n' | cmp - "$scratch/error"
    done

    cat > "$scratch/package-file.pleb" <<'PLEB'
import std/io
import std/process
import project

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() != 2 { return error("expected a base and a relative path") }
    found, lookup_error := project::candidates(args[0].clone(), args[1].clone())
    if lookup_error != noerr { return lookup_error }
    if found.is_some { return io::print(found.value) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/package-file.pleb" "$scratch/package-file" -l "$root/compiler"
    verify_native_image "$scratch/package-file"

    cat > "$scratch/guarded-arguments.pleb" <<'PLEB'
import std/io
import std/process
func sum(a: int, b: int) int { return a.clone() + b.clone() + a.clone() + b.clone() + a + b }
func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    left := if args[0].ends_with("/") { 2 } else { 4 }
    right := if args[1].starts_with("/") { 7 } else { 11 }
    return io::print(sum(left, right).to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-arguments.pleb" "$scratch/guarded-arguments"
    verify_native_image "$scratch/guarded-arguments"

    cat > "$scratch/single-dependency.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    argv, problem := process::args()
    if problem != noerr { return problem }
    paths: map<str,str>
    if argv.len() > 1 { paths.put("util", "/root") }
    found := paths.get(argv[0].clone())
    if found.is_some {
        if found.value.starts_with("/") { return io::print("absolute") }
        return io::print("relative")
    }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/single-dependency.pleb" "$scratch/single-dependency"
    verify_native_image "$scratch/single-dependency"


    package="$scratch/package-files"
    mkdir -p "$package/utility" "$package/sub"
    : > "$package/utility.pleb"
    : > "$package/utility/lib.pleb"
    : > "$package/sub/lib.pleb"
    test "$(/usr/bin/env -i "$scratch/package-file" "$package/" utility)" = "$package/utility.pleb"
    test "$(/usr/bin/env -i "$scratch/package-file" "$package" sub)" = "$package/sub/lib.pleb"
    test "$(/usr/bin/env -i "$scratch/package-file" "$package/sub" '')" = "$package/sub/lib.pleb"
    test "$(/usr/bin/env -i "$scratch/package-file" "$package/utility.pleb" '')" = "$package/utility.pleb"
    test "$(/usr/bin/env -i "$scratch/package-file" "$package" missing)" = missing
    ln -s cycle.pleb "$package/cycle.pleb"
    /usr/bin/env -i "$scratch/package-file" "$package" cycle > "$scratch/out" 2> "$scratch/error"
    printf 'missing\n' | cmp - "$scratch/out"
    test ! -s "$scratch/error"

    test "$(/usr/bin/env -i "$scratch/guarded-arguments" 'a/' /b)" = 27
    test "$(/usr/bin/env -i "$scratch/guarded-arguments" 'a/' b)" = 39
    test "$(/usr/bin/env -i "$scratch/guarded-arguments" a /b)" = 33
    test "$(/usr/bin/env -i "$scratch/guarded-arguments" a b)" = 45

    test "$(/usr/bin/env -i "$scratch/single-dependency" util extra)" = absolute
    test "$(/usr/bin/env -i "$scratch/single-dependency" missing extra)" = missing
    test "$(/usr/bin/env -i "$scratch/single-dependency" util)" = missing
    status=0
    /usr/bin/env -i "$scratch/single-dependency" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"

    cat > "$scratch/eager-path-argument.pleb" <<'PLEB'
import std/io
import std/process

func path(root: str, child: str) str {
    if child.starts_with("/") { return child }
    return root + "/" + child
}

func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    if args.len() == 3 { return io::print(path(args[-1].clone(), args[0].clone())) }
    return io::print(path(args[1].clone(), args[0].clone()))
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/eager-path-argument.pleb" "$scratch/eager-path-argument"
    verify_native_image "$scratch/eager-path-argument"
    test "$(/usr/bin/env -i "$scratch/eager-path-argument" /file base)" = /file
    test "$(/usr/bin/env -i "$scratch/eager-path-argument" file base)" = base/file
    for child in /file file; do
        status=0
        /usr/bin/env -i "$scratch/eager-path-argument" "$child" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
    done
    status=0
    /usr/bin/env -i "$scratch/eager-path-argument" /file base extra > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index is negative or out of range\n' | cmp - "$scratch/error"

    cat > "$scratch/saved-read-root.pleb" <<'PLEB'
import std/io
import std/process

func checked_root(file: str, root: str) (str, err) {
    text, issue := io::read_file(file)
    if issue != noerr { return "", error("root read failed") }
    return root, noerr
}

func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    root, problem := checked_root(args[0].clone(), args[1].clone())
    if problem != noerr { return problem }
    extra, later := io::read_file(args[3].clone())
    if later != noerr { return later }
    child := args[2].clone()
    path := if child.starts_with("/") || root == "" { child.clone() } else { root + "/" + child }
    result, failure := io::canonical_file(path)
    if failure != noerr { return failure }
    if result.is_some { return io::print(result.value) }
    return io::print("absent")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/saved-read-root.pleb" "$scratch/saved-read-root"
    verify_native_image "$scratch/saved-read-root"
    reader="$scratch/saved-read-root"
    sample="$scratch/root-marker"
    printf 'content\n' > "$sample"
    test "$(/usr/bin/env -i "$reader" "$sample" "$scratch" root-marker "$sample")" = "$sample"
    test "$(/usr/bin/env -i "$reader" "$sample" '' "$sample" "$sample")" = "$sample"
    test "$(/usr/bin/env -i "$reader" "$sample" "$scratch" absent-file "$sample")" = absent
    status=0
    /usr/bin/env -i "$reader" "$scratch/missing-root" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
    status=0
    /usr/bin/env -i "$reader" "$scratch/missing-root" "$scratch" root-marker "$sample" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'root read failed\n' | cmp - "$scratch/error"

    cat > "$scratch/checked-key-span.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    if args.len() == 0 { return io::print("skipped") }
    table: map<str, str>
    if args.len() > 3 { table.put("dep", "λ") }
    if args[0] == "large" {
        if (args[1].clone() + table[args[18446744073709551616].clone()].clone()).ends_with("λ") { return io::print("yes") }
        return io::print("no")
    }
    if (args[1].clone() + table[args[0].clone()].clone()).ends_with("λ") { return io::print("yes") }
    return io::print("no")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/checked-key-span.pleb" "$scratch/checked-key-span"
    verify_native_image "$scratch/checked-key-span"
    match_path="$scratch/checked-key-span"
    test "$(/usr/bin/env -i "$match_path")" = skipped
    test "$(/usr/bin/env -i "$match_path" dep prefix extra extra)" = yes
    for mode in missing large; do
        status=0
        /usr/bin/env -i "$match_path" "$mode" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
    done
    # This path indexes with the literal 2^64, which is not a valid index.
    status=0
    /usr/bin/env -i "$match_path" large prefix > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index is negative or out of range\n' | cmp - "$scratch/error"

    cat > "$scratch/dependency-map-equality.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func entries(source: str) map<str, str> {
    bytes := source.bytes()
    table: map<str, str>
    cursor := 0
    for cursor < bytes.len() {
        value := lexer::at(&bytes, cursor.clone())
        if value == 0x23 || value == 0x2f {
            table.put("dep", source.slice(cursor.clone(), cursor.clone() + 1))
        } else if value == 0x21 {
            table.put("other", "unrelated")
        }
        cursor = cursor + 1
    }
    return table
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    table := entries(source)
    entry := table.get(args[1])
    if entry.is_some {
        if entry.value == "/" { return io::print("slash") }
        if "#" != entry.value { return io::print("other") }
        return io::print("hash")
    }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/dependency-map-equality.pleb" "$scratch/dependency-map-equality" -l "$root/compiler"
    verify_native_image "$scratch/dependency-map-equality"
    printf '%s' '#/!' > "$scratch/map-equality-input"
    test "$(/usr/bin/env -i "$scratch/dependency-map-equality" "$scratch/map-equality-input" dep)" = slash
    test "$(/usr/bin/env -i "$scratch/dependency-map-equality" "$scratch/map-equality-input" other)" = other
    test "$(/usr/bin/env -i "$scratch/dependency-map-equality" "$scratch/map-equality-input" absent)" = missing
    printf '#' > "$scratch/map-equality-input"
    test "$(/usr/bin/env -i "$scratch/dependency-map-equality" "$scratch/map-equality-input" dep)" = hash
fi

cat > "$scratch/manifest-spans.pleb" <<'PLEB'
import std/fmt
import std/io
import std/process
import manifest

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    spans := manifest::line_spans(&bytes)
    first := spans.clone()[0]
    count := spans.len()
    last := spans[count.clone() - 1]
    result, format_error := fmt::sprintf("%d:%d %d:%d %d", first.0, first.1, last.0, last.1, count)
    if format_error != noerr { return format_error }
    return io::print(result)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-spans.pleb" "$scratch/manifest-spans" -l "$root/compiler"
verify_native_image "$scratch/manifest-spans"
: > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-spans" "$scratch/manifest-input")" = '0:0 0:0 1'
printf '%s\n' 'a#x' 'b' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-spans" "$scratch/manifest-input")" = '0:1 6:6 3'
printf '%s' 'a="é#λ"#c' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-spans" "$scratch/manifest-input")" = '0:9 0:9 1'
printf '%s' '  # final comment' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-spans" "$scratch/manifest-input")" = '0:2 0:2 1'
printf 'a\r\n\r\n#final' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-spans" "$scratch/manifest-input")" = '0:2 5:5 3'

if [ "$host" = linux ]; then
    cat > "$scratch/manifest-parser.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    name, dependencies, parse_error := manifest::parse(input)
    if parse_error != noerr { return parse_error }
    dependency := dependencies.get("example")
    selected := if dependency.is_some { dependency.value } else { "missing" }
    return io::print(name + "|" + selected)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-parser.pleb" "$scratch/manifest-parser" -l "$root/compiler"
    verify_native_image "$scratch/manifest-parser"
    manifest_program="$scratch/manifest-parser"
    check_manifest() {
        expected_status=$1
        printf '%s\n' "$2" > "$scratch/expected-manifest"
        shift 2
        status=0
        /usr/bin/env -i "$manifest_program" "$scratch/manifest-input" "$@" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq "$expected_status"
        if [ "$status" -eq 0 ]; then
            cmp "$scratch/expected-manifest" "$scratch/out"
            test ! -s "$scratch/error"
        else
            cmp "$scratch/expected-manifest" "$scratch/error"
            test ! -s "$scratch/out"
        fi
    }
    printf '%s\n' '[package]' "name = 'demo'" '[deps]' "example = { path = './λ=a#b' } # ignored" > "$scratch/manifest-input"
    check_manifest 0 'demo|./λ=a#b'
    printf '%s\r\n' '[deps.example]' "path = 'plain'" > "$scratch/manifest-input"
    check_manifest 0 '|plain'
    : > "$scratch/manifest-input"
    check_manifest 0 '|missing'
    printf '%s\n' '[deps]' 'example' > "$scratch/manifest-input"
    check_manifest 1 'expected a manifest key and value'
    printf '%s\n' '[deps]' 'example = { path }' > "$scratch/manifest-input"
    check_manifest 1 'expected a manifest key and value'
    printf '%s\n' '[deps]' 'example = { path = "\q" }' > "$scratch/manifest-input"
    check_manifest 1 'unsupported escape in a manifest path or name'
    printf '\377' > "$scratch/manifest-input"
    check_manifest 1 'stream did not contain valid UTF-8'

    cat > "$scratch/manifest-dependency-kind.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    name, dependencies, parse_error := manifest::parse(input)
    if parse_error != noerr { return parse_error }
    dependency := dependencies.get(args[1].clone())
    if dependency.is_some {
        if dependency.value.starts_with("/") { return io::print("absolute") }
        return io::print("relative")
    }
    return io::print("missing")
}
PLEB
    manifest_program="$scratch/manifest-dependency-kind"
    /usr/bin/env -i PATH= "$compiler" "$target" "$manifest_program.pleb" "$manifest_program" -l "$root/compiler"
    verify_native_image "$manifest_program"
    printf '%s\n' '[deps]' "abs = '/vendor/λ'" "rel = 'vendor/λ'" > "$scratch/manifest-input"
    check_manifest 0 absolute abs
    check_manifest 0 relative rel
    check_manifest 0 missing absent
    : > "$scratch/manifest-input"
    check_manifest 0 missing abs
    check_manifest 1 'index or key is out of range'
    printf '%s\n' '[deps]' 'abs = { wrong }' > "$scratch/manifest-input"
    check_manifest 1 'expected a manifest key and value' abs
fi

cat > "$scratch/manifest-span-predicate.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func nonempty(source: str, rows: &list<(int, int)>) bool {
    cursor := 0
    found := false
    for cursor < rows.len() {
        span := rows[cursor.clone()].clone()
        if source.slice(span.0, span.1).trim().len() != 0 { found = true }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if args.len() > 1 && nonempty(source, &rows) { return io::print("found") }
    return io::print("absent")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-span-predicate.pleb" "$scratch/manifest-span-predicate" -l "$root/compiler"
verify_native_image "$scratch/manifest-span-predicate"
# Only the appended final span has content.
printf ' # ignored\n  λ  ' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-span-predicate" "$scratch/manifest-input")" = absent
test "$(/usr/bin/env -i PATH= "$scratch/manifest-span-predicate" "$scratch/manifest-input" scan)" = found
# The first span is nonempty and the appended final span is empty.
printf 'a# ignored\n' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-span-predicate" "$scratch/manifest-input" scan)" = found
: > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-span-predicate" "$scratch/manifest-input" scan)" = absent

cat > "$scratch/manifest-view-match.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    if args.len() == 2 && source.trim().starts_with("") { return io::print("empty prefix") }
    if args.len() == 3 && source.trim().ends_with("") { return io::print("empty suffix") }
    view := source.slice(1, source.len() - 1).trim()
    if view.starts_with("λ=") && view.ends_with("#終") { return io::print("both") }
    if view.starts_with("λ=") { return io::print("prefix") }
    if view.ends_with("#終") { return io::print("suffix") }
    return io::print("neither")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-view-match.pleb" "$scratch/manifest-view-match"
verify_native_image "$scratch/manifest-view-match"
printf '%s' '{ λ=value#終 }' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input")" = both
printf '%s' '{λ=}' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input")" = prefix
printf '%s' '{#終}' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input")" = suffix
printf '%s' '{}' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input")" = neither
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input" probe)" = 'empty prefix'
test "$(/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input" probe probe)" = 'empty suffix'
printf '%s' 'λx}' > "$scratch/manifest-input"
status=0
/usr/bin/env -i PATH= "$scratch/manifest-view-match" "$scratch/manifest-input" > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -s "$scratch/out"
test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'

cat > "$scratch/manifest-frame-string.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func selected(source: str, rows: &list<(int, int)>) bool {
    cursor := 0
    heading := ""
    found := false
    for cursor < rows.len() {
        span := rows[cursor.clone()].clone()
        line := source.slice(span.0, span.1).trim()
        if line.starts_with("[") {
            heading = line
        } else if line != "" && heading.starts_with("[deps.") && heading.ends_with("λ]") {
            found = true
        }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if args.len() == 2 && selected(source, &rows) { return io::print("found") }
    return io::print("absent")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-frame-string.pleb" "$scratch/manifest-frame-string" -l "$root/compiler"
verify_native_image "$scratch/manifest-frame-string"
printf '%s\n%s' '[deps.λ]' 'entry' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-frame-string" "$scratch/manifest-input")" = absent
test "$(/usr/bin/env -i PATH= "$scratch/manifest-frame-string" "$scratch/manifest-input" check)" = found
printf '%s\n%s\n%s' '[deps.λ]' '[other]' 'entry' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-frame-string" "$scratch/manifest-input" check)" = absent
printf '%s\n%s' '[deps.x]' 'entry' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-frame-string" "$scratch/manifest-input" check)" = absent
printf '%s\n' 'entry' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-frame-string" "$scratch/manifest-input" check)" = absent

cat > "$scratch/manifest-row-split.pleb" <<'PLEB'
import manifest
import std/io
import std/process
import std/str

func matching(source: str, rows: &list<(int, int)>) bool {
    cursor := 0
    found := false
    for cursor < rows.len() {
        span := rows[cursor.clone()].clone()
        line := source.slice(span.0, span.1).trim()
        parts := line.split("=")
        if parts.len() > 1 {
            key := parts[0].clone().trim()
            rest := str::join("=", parts.slice(1, parts.len())).trim()
            if key == "name" && rest.starts_with("λ=") { found = true }
        }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if matching(source, &rows) { return io::print("found") }
    return io::print("absent")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-row-split.pleb" "$scratch/manifest-row-split" -l "$root/compiler"
verify_native_image "$scratch/manifest-row-split"
printf '%s\n%s' 'other = λ=x' 'name = λ==x' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-row-split" "$scratch/manifest-input")" = found
printf '%s\n%s\n' 'name = λ=x' 'other = x' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-row-split" "$scratch/manifest-input")" = found
printf '%s\n%s' 'name =' 'other = λ=x' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-row-split" "$scratch/manifest-input")" = absent
: > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-row-split" "$scratch/manifest-input")" = absent

cat > "$scratch/manifest-split-tail-byte.pleb" <<'PLEB'
import manifest
import std/io
import std/process
import std/str

func matching(source: str, rows: &list<(int, int)>) bool {
    cursor := 0
    found := false
    for cursor < rows.len() {
        span := rows[cursor.clone()].clone()
        line := source.slice(span.0, span.1).trim()
        parts := line.split("=")
        if parts.len() > 1 {
            key := parts[0].clone().trim()
            rest := str::join("=", parts.slice(1, parts.len())).trim()
            bytes := rest.bytes()
            first := bytes.get(0)
            if first.is_some {
                if key == "name" && first.value == 0xce { found = true }
            }
        }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if matching(source, &rows) { return io::print("found") }
    return io::print("absent")
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-split-tail-byte.pleb" "$scratch/manifest-split-tail-byte" -l "$root/compiler"
verify_native_image "$scratch/manifest-split-tail-byte"
printf '%s\n%s' 'name =' 'name = λ==x' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-split-tail-byte" "$scratch/manifest-input")" = found
printf '%s\n%s' 'name = λ=x' 'name =' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-split-tail-byte" "$scratch/manifest-input")" = found
printf '%s\n%s' 'name = value#λ=' 'wrong = λ=x' > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-split-tail-byte" "$scratch/manifest-input")" = absent
: > "$scratch/manifest-input"
test "$(/usr/bin/env -i PATH= "$scratch/manifest-split-tail-byte" "$scratch/manifest-input")" = absent

if [ "$target" != macos-x86_64 ]; then
    cat > "$scratch/environment-paths.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    paths, problem := process::paths("PLEB_PATH")
    if problem != noerr { return problem }
    if paths.len() == 0 { return io::print("empty") }
    if paths.len() == 1 { return io::print("one:" + paths[0]) }
    return io::print(paths.len().to_str() + ":" + paths[0] + ":" + paths[1])
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/environment-paths.pleb" "$scratch/environment-paths"
    verify_native_image "$scratch/environment-paths"
    test "$(/usr/bin/env -i "$scratch/environment-paths")" = empty
    test "$(/usr/bin/env -i PLEB_PATH= "$scratch/environment-paths")" = empty
    test "$(/usr/bin/env -i PLEB_PATH=::: "$scratch/environment-paths")" = empty
    test "$(/usr/bin/env -i PLEB_PATH_EXTRA=ignored PLEB_PATH=':λ:' "$scratch/environment-paths")" = 'one:λ'
    test "$(/usr/bin/env -i PLEB_PATH=':one::δε:three:' "$scratch/environment-paths")" = '3:one:δε'
    status=0
    /usr/bin/env -i PLEB_PATH="$(printf 'valid:\377')" "$scratch/environment-paths" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'search path is not valid UTF-8'

    if [ "$host" = linux ]; then
        cat > "$scratch/env-iteration.pleb" <<'PLEB'
import std/io
import std/process

func last(paths: &list<str>) str {
    selected := ""
    for index := 0; index < paths.len(); index = index + 1 {
        selected = paths[index.clone()].clone()
    }
    return selected
}

func main() err {
    paths, problem := process::paths("PLEB_PATH")
    if problem != noerr { return problem }
    return io::print(last(&paths))
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/env-iteration.pleb" "$scratch/env-iteration"
        verify_native_image "$scratch/env-iteration"
        test -z "$(/usr/bin/env -i "$scratch/env-iteration")"
        test "$(/usr/bin/env -i PLEB_PATH=':first::λ:' "$scratch/env-iteration")" = λ

        cat > "$scratch/argv-iteration.pleb" <<'PLEB'
import std/io
import std/process

func last(paths: &list<str>) str {
    selected := ""
    for index := 0; index < paths.len(); index = index + 1 {
        selected = paths[index.clone()].clone()
    }
    return selected
}

func main() err {
    paths, problem := process::args()
    if problem != noerr { return problem }
    return io::print(last(&paths))
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/argv-iteration.pleb" "$scratch/argv-iteration"
        verify_native_image "$scratch/argv-iteration"
        test -z "$(/usr/bin/env -i "$scratch/argv-iteration")"
        test "$(/usr/bin/env -i "$scratch/argv-iteration" first λ 🪶)" = 🪶
        test -z "$(/usr/bin/env -i "$scratch/argv-iteration" first '')"
        cat > "$scratch/nested-env-iteration.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func last(paths: &list<str>) str {
    selected := ""
    for index := 0; index < paths.len(); index = index + 1 {
        selected = paths[index.clone()].clone()
    }
    return selected
}

func pick(source: str, paths: &list<str>) str {
    bytes := source.bytes()
    selected := ""
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x2b { selected = last(paths) }
        cursor = cursor + 1
    }
    return selected
}

func main() err {
    paths, paths_error := process::paths("PLEB_PATH")
    if paths_error != noerr { return paths_error }
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(pick(source.clone(), &paths) + "|" + source)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-env-iteration.pleb" \
            "$scratch/nested-env-iteration" -l "$root/compiler"
        verify_native_image "$scratch/nested-env-iteration"
        printf '%s' '+λ' > "$scratch/nested-path-input"
        test "$(/usr/bin/env -i PLEB_PATH='first:🪶' "$scratch/nested-env-iteration" "$scratch/nested-path-input")" = \
            '🪶|+λ'
        printf '%s' 'λ' > "$scratch/nested-path-input"
        test "$(/usr/bin/env -i PLEB_PATH='first:🪶' "$scratch/nested-env-iteration" "$scratch/nested-path-input")" = \
            '|λ'

        cat > "$scratch/nested-argv-iteration.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func last(paths: &list<str>) str {
    selected := ""
    for index := 0; index < paths.len(); index = index + 1 {
        selected = paths[index.clone()].clone()
    }
    return selected
}

func pick(source: str, paths: &list<str>) str {
    bytes := source.bytes()
    selected := ""
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x2b { selected = last(paths) }
        cursor = cursor + 1
    }
    return selected
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(pick(source.clone(), &args) + "|" + source)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-argv-iteration.pleb" \
            "$scratch/nested-argv-iteration" -l "$root/compiler"
        verify_native_image "$scratch/nested-argv-iteration"
        test "$(/usr/bin/env -i "$scratch/nested-argv-iteration" "$scratch/nested-path-input" last)" = '|λ'
        printf '%s' '+λ' > "$scratch/nested-path-input"
        test "$(/usr/bin/env -i "$scratch/nested-argv-iteration" "$scratch/nested-path-input" last)" = 'last|+λ'
    fi

    cat > "$scratch/node-storage.pleb" <<'PLEB'
import std/io
import std/process
import lexer
type Node = (str, str, int, int, list<int>)
func children(source: str) list<int> {
    ids: list<int>
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x61 { ids.push(cursor.clone()) }
        cursor = cursor + 1
    }
    return ids
}
func nodes(source: str, ids: list<int>) list<Node> {
    bytes := source.bytes()
    result: list<Node>
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 {
            if ids.len() == 2 {
                result.push(("marker", "#", cursor.clone(), cursor.clone() + 1, ids.clone()))
            } else {
                result.push(("marker", "#", cursor.clone(), cursor.clone() + 1, ids.clone().slice(1, cursor.clone())))
            }
        }
        cursor = cursor + 1
    }
    return result
}
func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    ids := children(source.clone())
    if ids.len() == 0 { return io::print("no children") }
    tree := nodes(source, ids)
    entry := tree.get(1)
    if entry.is_some {
        node := entry.value
        if node.0 == "marker" && node.2 >= 1 {
            return io::print(node.0.clone() + ":" + node.2.to_str() + ":" + node.3.to_str() + ":" + node.4.len().to_str())
        }
        return io::print("other")
    }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/node-storage.pleb" "$scratch/node-storage" -l "$root/compiler"
    verify_native_image "$scratch/node-storage"
    printf '%s' '#aa#' > "$scratch/node-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-storage" "$scratch/node-input")" = 'marker:3:4:2'
    printf '%s' '#aa' > "$scratch/node-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-storage" "$scratch/node-input")" = missing
    printf '%s' 'a#aa#a' > "$scratch/node-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-storage" "$scratch/node-input")" = 'marker:4:5:3'
    printf '%s' 'x' > "$scratch/node-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-storage" "$scratch/node-input")" = 'no children'
    printf '%s' 'aaa###' > "$scratch/node-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/node-storage" "$scratch/node-input" > "$scratch/node-output" 2> "$scratch/node-error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/node-output"
    test "$(cat "$scratch/node-error")" = 'list slice is out of range'

    cat > "$scratch/node-dense.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    nodes: list<(str,str,int,int,list<int>)>
    cursor := 0
    for cursor < source.len() {
        nodes.push(("node", "x", cursor.clone(), cursor + 1, [17, 23]))
        cursor = cursor + 1
    }
    found := nodes.get(source.len() - 1)
    if found.is_some { return io::print(found.value.0.clone() + ":" + found.value.3.to_str() + ":" + found.value.4.len().to_str()) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/node-dense.pleb" "$scratch/node-dense"
    verify_native_image "$scratch/node-dense"
    dd if=/dev/zero of="$scratch/node-input" bs=4096 count=4 2>/dev/null
    test "$(/usr/bin/env -i PATH= "$scratch/node-dense" "$scratch/node-input")" = 'node:16384:2'

    cat > "$scratch/list-extension.pleb" <<'PLEB'
import std/io
import std/process

type Node = (str, str, int, int, list<int>)

func suffix(source: str) list<Node> {
    rows: list<Node>
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        current := bytes.get(cursor.clone())
        if current.is_some {
            if current.value == 0x23 {
                rows.push(("marker", "#", cursor.clone(), cursor.clone() + 1, [17, 23]))
            }
        }
        cursor = cursor + 1
    }
    return rows
}

func combine(source: str, tail: &list<Node>, repeat: bool) list<Node> {
    rows: list<Node> = [("head", "h", 0, 0, [7])]
    cursor := 0
    for cursor < source.len() {
        if cursor == 0 || repeat { rows = rows + tail.clone() }
        cursor = cursor + 1
    }
    return rows
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    tail := suffix(input.clone())
    if tail.len() > 100000 { return error("fixture too large") }
    all := combine(input, &tail, args.len() > 1)
    first := all.get(0)
    last := all.get(all.len() - 1)
    if first.is_some {
        if last.is_some {
            return io::print(first.value.0.clone() + ":" + last.value.0.clone() + ":" +
                last.value.2.to_str() + ":" + last.value.4.len().to_str() + ":" + all.len().to_str())
        }
    }
    return error("missing node")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/list-extension.pleb" "$scratch/list-extension"
    verify_native_image "$scratch/list-extension"
    : > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/list-extension" "$scratch/node-input")" = 'head:head:0:1:1'
    printf '%s' 'a#b#' > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/list-extension" "$scratch/node-input")" = 'head:marker:3:2:3'
    printf '%s' '####' > "$scratch/node-input"
    if [ "$host" = linux ]; then
        test "$(/usr/bin/env -i "$scratch/list-extension" "$scratch/node-input" repeat)" = 'head:marker:3:2:17'
        dd if=/dev/zero bs=1024 count=1 2>/dev/null | tr '\000' '#' > "$scratch/growth-input"
        status=0
        (
            set +x
            /usr/bin/env -i /bin/sh -c 'ulimit -v 16384 || exit 2; exec "$1" "$2" "$3"' _ \
                "$scratch/list-extension" "$scratch/growth-input" repeat \
                > "$scratch/out" 2> "$scratch/error"
        ) || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = 'out of memory'
    else
        status=0
        /usr/bin/env -i "$scratch/list-extension" "$scratch/node-input" repeat \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = 'could not allocate native list'
    fi

    cat > "$scratch/nested-list.pleb" <<'PLEB'
import std/io
import std/process

type Node = (str, str, int, int, list<int>)

func suffix(source: str) list<Node> {
    rows: list<Node>
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        current := bytes.get(cursor.clone())
        if current.is_some {
            if current.value == 0x23 {
                rows.push(("marker", "#", cursor.clone(), cursor.clone() + 1, [17, 23]))
            }
        }
        cursor = cursor + 1
    }
    return rows
}

struct Arena {
    seen: bool,
    nodes: list<Node>,
}

func store(target: &mut Arena, values: list<Node>) {
    target.seen = true
    for value in values { target.nodes.push(value) }
}

func combine(source: str, enabled: bool) (bool, list<Node>) {
    arena := Arena{seen: false, nodes: [("head", "h", 0, 0, [7])]}
    cursor := 0
    for cursor < source.len() {
        if enabled {
            current := source.bytes().get(cursor.clone())
            if current.is_some {
                if current.value == 0x23 {
                    rows := suffix(source.slice(cursor.clone(), source.len()))
                    store(&mut arena, rows)
                }
            }
        }
        cursor = cursor + 1
    }
    return arena.seen, arena.nodes
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    seen, all := combine(input, args.len() > 1)
    tag := if seen { "seen:" } else { "plain:" }
    first := all.get(0)
    last := all.get(all.len() - 1)
    previous := all.get(2)
    saved := if previous.is_some { previous.value.2.to_str() } else { "-" }
    if first.is_some {
        if last.is_some {
            return io::print(tag + first.value.0.clone() + ":" + last.value.0.clone() + ":" +
                last.value.2.to_str() + ":" + last.value.4.len().to_str() + ":" + all.len().to_str() + ":" + saved)
        }
    }
    return error("missing node")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-list.pleb" "$scratch/nested-list"
    verify_native_image "$scratch/nested-list"
    : > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/nested-list" "$scratch/node-input" enable)" = 'plain:head:head:0:1:1:-'
    printf '%s' '..#...#...#.....' > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/nested-list" "$scratch/node-input")" = 'plain:head:head:0:1:1:-'
    test "$(/usr/bin/env -i "$scratch/nested-list" "$scratch/node-input" enable)" = 'seen:head:marker:0:2:7:4'
    printf '%s' '##' > "$scratch/node-input"
    if [ "$host" = linux ]; then
        test "$(/usr/bin/env -i "$scratch/nested-list" "$scratch/node-input" enable)" = 'seen:head:marker:0:2:4:1'
    else
        status=0
        /usr/bin/env -i "$scratch/nested-list" "$scratch/node-input" enable > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = 'could not allocate native list'
    fi

    cat > "$scratch/nested-list-unused.pleb" <<'PLEB'
import std/io
import std/process

type Node = (str, str, int, int, list<int>)

func suffix(source: str) list<Node> {
    rows: list<Node>
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        current := bytes.get(cursor.clone())
        if current.is_some {
            if current.value == 0x23 {
                rows.push(("marker", "#", cursor.clone(), cursor.clone() + 1, [17, 23]))
            }
        }
        cursor = cursor + 1
    }
    return rows
}

func combine(source: str, enabled: bool) bool {
    rows: list<Node> = [("head", "h", 0, 0, [7])]
    cursor := 0
    for cursor < source.len() {
        if enabled {
            current := source.bytes().get(cursor.clone())
            if current.is_some {
                if current.value == 0x23 {
                    tail := suffix(source.slice(2, source.len()))
                    for row in tail { rows.push(row) }
                }
            }
        }
        cursor = cursor + 1
    }
    return enabled
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    result := combine(input, args.len() > 1)
    return io::print(if result { "enabled" } else { "disabled" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-list-unused.pleb" "$scratch/nested-list-unused"
    verify_native_image "$scratch/nested-list-unused"
    printf '%s' '#' > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/nested-list-unused" "$scratch/node-input")" = disabled
    status=0
    /usr/bin/env -i "$scratch/nested-list-unused" "$scratch/node-input" enable > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'
    printf '%s' '#!' > "$scratch/node-input"
    test "$(/usr/bin/env -i "$scratch/nested-list-unused" "$scratch/node-input" enable)" = enabled

    cat > "$scratch/break-progress.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func stop_after_marker(bytes: &list<byte>) (int, list<int>) {
    cursor := 0
    hits: list<int>
    for cursor < bytes.len() {
        if lexer::at(bytes, cursor.clone()) == 0x23 {
            hits.push(cursor.clone())
            cursor = cursor + 1
            break
        }
        cursor = cursor + 1
    }
    return cursor, hits
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, problem := io::read_file(args[0])
    if problem != noerr { return problem }
    bytes := source.bytes()
    end, hits := stop_after_marker(&bytes)
    return io::print(end.to_str() + ":" + hits.len().to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/break-progress.pleb" "$scratch/break-progress" -l "$root/compiler"
    printf '%s' 'λλ#a' > "$scratch/break-input"
    test "$(/usr/bin/env -i PATH= "$scratch/break-progress" "$scratch/break-input")" = '5:1'
    printf '%s' 'abc' > "$scratch/break-input"
    test "$(/usr/bin/env -i PATH= "$scratch/break-progress" "$scratch/break-input")" = '3:0'

    cat > "$scratch/list-copy.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    values: list<int>
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 { values.push(cursor.clone()) }
        cursor = cursor + 1
    }
    original := values.clone()
    if original.len() == 0 { return io::print("no hits") }
    values.push(99)
    values.push(199)
    values = if args.len() == 1 { original.clone() } else {
        if args.len() == 2 { values } else { [] }
    }
    next := 0
    for next < bytes.len() {
        if lexer::at(&bytes, next.clone()) == 0x21 { values.push(next.clone() + 100) }
        next = next + 1
    }
    if args.len() == 2 {
        return io::print(values.clone()[1].to_str() + ":" + values.clone()[2].to_str() + ":" + values.len().to_str())
    }
    first := values.clone()[0]
    return io::print(original.len().to_str() + ":" + values.len().to_str() + ":" + first.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/list-copy.pleb" "$scratch/list-copy" -l "$root/compiler"
    printf '%s' 'a#!!' > "$scratch/copy-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-copy" "$scratch/copy-input")" = '1:3:1'
    test "$(/usr/bin/env -i PATH= "$scratch/list-copy" "$scratch/copy-input" carry)" = '99:199:5'
    test "$(/usr/bin/env -i PATH= "$scratch/list-copy" "$scratch/copy-input" new list)" = '1:2:102'

    cat > "$scratch/list-stack.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    stack := [17, 23]
    cursor := 0
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x2d { stack.pop() }
        else if marker == 0x23 {
            keep := stack.len() - 1
            stack = stack.slice(0, keep)
            stack.push(cursor.clone() + 100)
        } else { stack.push(cursor.clone()) }
        cursor = cursor + 1
    }
    count := stack.len()
    if count == 0 { return io::print("empty") }
    last := stack[count.clone() - 1]
    return io::print(count.to_str() + ":" + last.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/list-stack.pleb" "$scratch/list-stack" -l "$root/compiler"
    : > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input")" = '2:23'
    printf '%s' '---' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input")" = 'empty'
    printf '%s' 'abc' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input")" = '5:2'
    printf '%s' 'abc--d' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input")" = '4:5'
    printf '%s' 'ab##' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input")" = '4:103'
    printf '%s' '--#' > "$scratch/stack-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/list-stack" "$scratch/stack-input" > "$scratch/stack-output" 2> "$scratch/stack-error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/stack-output"
    test "$(cat "$scratch/stack-error")" = 'index is negative or out of range'

    cat > "$scratch/task-stack.pleb" <<'PLEB'
import std/io
import std/process
import lexer

type Task = (str, str, int, int, int)

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    stack: list<Task>
    cursor := 0
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x2d { stack.pop() }
        else if marker == 0x23 {
            before := stack.len()
            stack.pop()
            stack.push(("first", "item", cursor.clone(), cursor.clone() + 1, before.clone()))
            stack.push(("second", "item", cursor.clone(), cursor.clone() + 2, before + 10))
        } else if marker == 0x21 && stack.len() != 0 {
            previous := stack[stack.len() - 1].clone()
            stack.pop()
            stack.push((previous.1, previous.0, previous.3, previous.2, previous.4))
        } else {
            stack.push(("task", "item", cursor.clone(), cursor.clone() + 1, cursor.clone() + 10))
        }
        cursor = cursor + 1
    }
    count := stack.len()
    if count == 0 { return io::print("empty") }
    last := stack[count.clone() - 1]
    if last.4 < 12 { return io::print("short") }
    return io::print(last.0 + ":" + last.1 + ":" + last.2.to_str() + ":" + last.3.to_str() + ":" + last.4.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/task-stack.pleb" "$scratch/task-stack" -l "$root/compiler"
    printf '%s' '--' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/task-stack" "$scratch/stack-input")" = empty
    printf '%s' 'abc--d' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/task-stack" "$scratch/stack-input")" = 'task:item:5:6:15'
    printf '%s' 'a' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/task-stack" "$scratch/stack-input")" = short
    printf '%s' 'abc#' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/task-stack" "$scratch/stack-input")" = 'second:item:3:5:13'
    printf '%s' 'abc#!' > "$scratch/stack-input"
    test "$(/usr/bin/env -i PATH= "$scratch/task-stack" "$scratch/stack-input")" = 'item:second:5:3:13'

    cat > "$scratch/nested-task-stack.pleb" <<'PLEB'
import std/io
import std/process
import lexer

type Task = (str, str, int, int, int)

func has_task(text: str) bool {
    bytes := text.bytes()
    tasks: list<Task> = [("seed", "item", 0, 0, 1)]
    cursor := 0
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x3b { break }
        if marker == 0x2d { tasks.pop() }
        else if marker == 0x2b {
            tasks.push(("more", "item", cursor.clone(), cursor.clone() + 1, 1))
        }
        cursor = cursor + 1
    }
    return tasks.len() != 0
}

func check(source: str, enabled: bool) bool {
    bytes := source.bytes()
    cursor := 0
    found := false
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x3a && enabled.clone() {
            if has_task(source.slice(cursor.clone() + 1, bytes.len())) { found = true }
        }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    if check(source, args.len() > 1) { return io::print("found") }
    return io::print("absent")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-task-stack.pleb" "$scratch/nested-task-stack" -l "$root/compiler"
    verify_native_image "$scratch/nested-task-stack"
    printf '%s' ':-;:;' > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/nested-task-stack" "$scratch/stack-input")" = absent
    test "$(/usr/bin/env -i "$scratch/nested-task-stack" "$scratch/stack-input" scan)" = found
    printf '%s' ':-;:-;' > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/nested-task-stack" "$scratch/stack-input" scan)" = absent
    printf '%s' ':--+;' > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/nested-task-stack" "$scratch/stack-input" scan)" = found
    : > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/nested-task-stack" "$scratch/stack-input" scan)" = absent

    cat > "$scratch/range-lookahead.pleb" <<'PLEB'
func loops(enabled: bool, values: list<int>) int {
    total := 0
    for { break }
    for enabled { break }
    for index := 0; index < 1; index = index + 1 {
        total = total + index
    }
    for value in values.clone() {
        total = total + value
    }
    for value, position in values {
        total = total + value + position
    }
    return total
}

func main() err {
    if loops(true, [1, 2]) != 7 { return error("wrong loop result") }
    return noerr
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/range-lookahead.pleb" "$scratch/range-lookahead"
    verify_native_image "$scratch/range-lookahead"
    /usr/bin/env -i PATH= "$scratch/range-lookahead"

    cat > "$scratch/compact-trivia.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    raw, lex_error := lexer::lex(source)
    if lex_error != noerr { return lex_error }
    compacted := lexer::compact_trivia(&raw)
    return io::print(compacted.len().to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/compact-trivia.pleb" "$scratch/compact-trivia" -l "$root/compiler"
    verify_native_image "$scratch/compact-trivia"
    : > "$scratch/trivia-input"
    test "$(/usr/bin/env -i PATH= "$scratch/compact-trivia" "$scratch/trivia-input")" = 1
    printf '\n' > "$scratch/trivia-input"
    test "$(/usr/bin/env -i PATH= "$scratch/compact-trivia" "$scratch/trivia-input")" = 2
    printf '\n\n\n\n' > "$scratch/trivia-input"
    test "$(/usr/bin/env -i PATH= "$scratch/compact-trivia" "$scratch/trivia-input")" = 3
    printf 'abc\n# παράδειγμα\r\n\nxyz' > "$scratch/trivia-input"
    test "$(/usr/bin/env -i PATH= "$scratch/compact-trivia" "$scratch/trivia-input")" = 5

    cat > "$scratch/cursor-from-list-length.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int)>
struct Cursor { next: int, }

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1))
            }
        }
    }
    return rows
}

func advance(cursor: &mut Cursor) {
    cursor.next = cursor.next + 1
}

func visit(rows: &Rows, initial: int) int {
    cursor := Cursor{next: initial}
    for step := 0; step < rows.len() * 3 + 1; step = step + 1 {
        advance(&mut cursor)
    }
    return cursor.next
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    rows := collect(source)
    initial := rows.len()
    return io::print(visit(&rows, initial).to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/cursor-from-list-length.pleb" "$scratch/cursor-from-list-length"
    verify_native_image "$scratch/cursor-from-list-length"
    : > "$scratch/cursor-input"
    test "$(/usr/bin/env -i PATH= "$scratch/cursor-from-list-length" "$scratch/cursor-input")" = 1
    printf '#' > "$scratch/cursor-input"
    test "$(/usr/bin/env -i PATH= "$scratch/cursor-from-list-length" "$scratch/cursor-input")" = 5
    printf '##Ω#' > "$scratch/cursor-input"
    test "$(/usr/bin/env -i PATH= "$scratch/cursor-from-list-length" "$scratch/cursor-input")" = 13

    cat > "$scratch/guarded-record-initializer.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1, [offset.clone()]))
            }
        }
    }
    return rows
}

func count(input: &Rows, initial: Rows) int {
    for step := 0; step < input.len() * 2 + 1; step = step + 1 {
        initial.push(("end", "", 0, 0, [11]))
    }
    item := initial.get(input.len())
    if item.is_some { return item.value.2.clone() }
    return -1
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    tail: Rows = if args.len() > 1 { [("optional", "", 41, 0, [41])] } else { [] }
    initial := rows.clone() + tail
    initial.push(("suffix", "", 57, 0, [57]))
    return io::print(count(&rows, initial).to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-record-initializer.pleb" "$scratch/guarded-record-initializer"
    verify_native_image "$scratch/guarded-record-initializer"
    : > "$scratch/initializer-input"
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-record-initializer" "$scratch/initializer-input")" = 57
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-record-initializer" "$scratch/initializer-input" optional)" = 41
    printf '##Ω#' > "$scratch/initializer-input"
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-record-initializer" "$scratch/initializer-input")" = 57
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-record-initializer" "$scratch/initializer-input" optional)" = 41

    cat > "$scratch/record-sequence.pleb" <<'PLEB'
import std/io
import std/process

type Node = (str, str, int, int, list<int>)

func suffix(source: str) list<Node> {
    rows: list<Node>
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        current := bytes.get(cursor.clone())
        if current.is_some {
            if current.value == 0x23 {
                rows.push(("marker", "#", cursor.clone(), cursor.clone() + 1, [17, 23]))
            }
        }
        cursor = cursor + 1
    }
    return rows
}

struct Rows { rows: list<Node>, }

func add_rows(store: &mut Rows, tail: &list<Node>, repeat: bool, cursor: int) {
    previous := store.rows.len()
    if cursor == 0 || repeat {
        selected := if repeat { tail.clone() } else { [] }
        store.rows = store.rows + selected
    }
    store.rows.push(("end", "", cursor.clone(), previous.clone(), [previous.clone(), cursor.clone()]))
    if cursor == 4 {
        store.rows.push(("extra", "", cursor.clone(), previous.clone(), [previous.clone(), cursor.clone()]))
    }
}

func combine(source: str, tail: &list<Node>, repeat: bool) list<Node> {
    store := Rows{rows: [("head", "h", 0, 0, [7])]}
    cursor := 0
    for cursor < source.len() {
        add_rows(&mut store, tail, repeat.clone(), cursor.clone())
        cursor = cursor + 4
    }
    return store.rows
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    tail := suffix(input.clone())
    if tail.len() > 100000 { return error("fixture too large") }
    all := combine(input, &tail, args.len() > 1)
    first := all.get(0)
    last := all.get(all.len() - 1)
    if first.is_some {
        if last.is_some {
            return io::print(first.value.0.clone() + ":" + last.value.0.clone() + ":" +
                last.value.2.to_str() + ":" + last.value.3.to_str() + ":" + last.value.4.len().to_str() + ":" + all.len().to_str() + ":" + tail.len().to_str())
        }
    }
    return error("missing node")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-sequence.pleb" "$scratch/record-sequence"
    verify_native_image "$scratch/record-sequence"
    : > "$scratch/sequence-input"
    test "$(/usr/bin/env -i "$scratch/record-sequence" "$scratch/sequence-input" enabled)" = 'head:head:0:0:1:1:0'
    printf '%s' 'abc#defg' > "$scratch/sequence-input"
    test "$(/usr/bin/env -i "$scratch/record-sequence" "$scratch/sequence-input")" = 'head:extra:4:2:2:4:1'
    test "$(/usr/bin/env -i "$scratch/record-sequence" "$scratch/sequence-input" enabled)" = 'head:extra:4:3:2:6:1'

    cat > "$scratch/offset-choice-facts.pleb" <<'PLEB'
import std/io
import std/process

type Row = (str,str,int,int,list<int>)

func spans(source: str, changed: bool) list<Row> {
    bytes := source.bytes()
    rows: list<Row>
    cursor := 0
    for cursor < bytes.len() {
        first := if changed && cursor == 0 { cursor.clone() + 3 } else { cursor.clone() }
        last := if changed && cursor == 0 { cursor.clone() + 7 } else { cursor.clone() + 1 }
        rows.push(("row", "", first, last, [0]))
        cursor = cursor + 1
    }
    return rows
}

func main() err {
    arguments, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input, reading := io::read_file(arguments[0].clone())
    if reading != noerr { return reading }
    rows := spans(input, arguments.len() > 1)
    checked := rows.get(if arguments.len() > 2 { 1 } else { 0 })
    if checked.is_some { return io::print(checked.value.2.to_str() + ":" + checked.value.3.to_str()) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/offset-choice-facts.pleb" "$scratch/offset-choice-facts"
    verify_native_image "$scratch/offset-choice-facts"
    : > "$scratch/offset-input"
    test "$(/usr/bin/env -i "$scratch/offset-choice-facts" "$scratch/offset-input")" = missing
    printf '%s' 'xy' > "$scratch/offset-input"
    test "$(/usr/bin/env -i "$scratch/offset-choice-facts" "$scratch/offset-input")" = '0:1'
    test "$(/usr/bin/env -i "$scratch/offset-choice-facts" "$scratch/offset-input" changed)" = '3:7'
    test "$(/usr/bin/env -i "$scratch/offset-choice-facts" "$scratch/offset-input" changed later)" = '1:2'

    cat > "$scratch/staged-list-counts.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func append_value(values: list<int>, marker: int) list<int> {
    values.push(marker)
    return values
}

func counts(source: str) list<int> {
    bytes := source.bytes()
    values: list<int>
    cursor := 0
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        staged := if marker == 0x2b { values.clone() + [1, 2] } else { append_value(values.clone(), 7) }
        values.push(staged.len())
        cursor = cursor + 1
    }
    return values
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    text, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    values := counts(text)
    result := values.get(args.len() - 1)
    if result.is_some { return io::print(result.value.to_str()) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/staged-list-counts.pleb" "$scratch/staged-list-counts" -l "$root/compiler"
    verify_native_image "$scratch/staged-list-counts"
    printf '%s' '+x+' > "$scratch/count-input"
    test "$(/usr/bin/env -i "$scratch/staged-list-counts" "$scratch/count-input")" = 2
    test "$(/usr/bin/env -i "$scratch/staged-list-counts" "$scratch/count-input" second)" = 2
    test "$(/usr/bin/env -i "$scratch/staged-list-counts" "$scratch/count-input" second third)" = 4
    test "$(/usr/bin/env -i "$scratch/staged-list-counts" "$scratch/count-input" second third fourth)" = missing
    : > "$scratch/count-input"
    test "$(/usr/bin/env -i "$scratch/staged-list-counts" "$scratch/count-input")" = missing

    cat > "$scratch/scaled-record-count.pleb" <<'PLEB'
import std/io
import std/process
import manifest

struct Cursor {
    index: int,
}

func set_index(cursor: &mut Cursor, index: int) {
    cursor.index = index
}

func walk(rows: &list<(int,int)>, start: int, initial: int) (int, int) {
    position := start
    cursor := Cursor{index: initial}
    for position < rows.len() * 2 + 1 {
        if position == 2 && cursor.index < 10 { set_index(&mut cursor, position.clone() + 7) }
        position = position + 1
    }
    return position, cursor.index
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    start := if args.len() == 2 { 4611686018427388413 } else { 0 }
    initial := if args.len() == 3 { 4611686018427388413 } else { 0 }
    count, index := walk(&rows, start, initial)
    return io::print(count.to_str() + ":" + index.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/scaled-record-count.pleb" "$scratch/scaled-record-count" -l "$root/compiler"
    : > "$scratch/count-input"
    test "$(/usr/bin/env -i PATH= "$scratch/scaled-record-count" "$scratch/count-input")" = '3:9'
    printf 'a\n' > "$scratch/count-input"
    test "$(/usr/bin/env -i PATH= "$scratch/scaled-record-count" "$scratch/count-input")" = '5:9'
    test "$(/usr/bin/env -i PATH= "$scratch/scaled-record-count" "$scratch/count-input" skip)" = '4611686018427388413:0'
    test "$(/usr/bin/env -i PATH= "$scratch/scaled-record-count" "$scratch/count-input" carry index)" = '5:4611686018427388413'

    cat > "$scratch/helper-append.pleb" <<'PLEB'
import std/io
import std/process
import lexer

struct Scan {
    cursor: int,
    found: list<int>,
}

func record_hit(scan: &mut Scan) {
    scan.found.push(scan.cursor.clone())
}

func positions(bytes: &list<byte>) list<int> {
    scan := Scan{cursor: 0, found: []}
    for scan.cursor < bytes.len() {
        if lexer::at(bytes, scan.cursor.clone()) == 0x23 { record_hit(&mut scan) }
        scan.cursor = scan.cursor.clone() + 1
    }
    return scan.found
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    offsets := positions(&bytes)
    hit := offsets.get(1)
    if hit.is_some { return io::print(hit.value.to_str()) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/helper-append.pleb" "$scratch/helper-append" -l "$root/compiler"
    printf '%s' 'λ#a#' > "$scratch/helper-input"
    test "$(/usr/bin/env -i PATH= "$scratch/helper-append" "$scratch/helper-input")" = 4

    cat > "$scratch/nested-scan.pleb" <<'PLEB'
import std/io
import std/process
import manifest

func scan(rows: &list<(int, int)>, start: int) int {
    cursor := start
    for cursor < rows.len() {
        if rows[cursor.clone()].0 >= 3 { break }
        cursor = cursor + 1
    }
    return cursor
}

func visited(rows: &list<(int, int)>) list<int> {
    positions: list<int>
    cursor := 0
    for cursor < rows.len() {
        positions.push(cursor.clone())
        cursor = scan(rows, cursor + 1)
    }
    return positions
}

struct ScanState {
    cursor: int,
    marked: bool,
}

func initial(later: bool) ScanState {
    if later { return ScanState{cursor: 3, marked: false} }
    return ScanState{cursor: 0, marked: false}
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if args.len() > 1 {
        state := initial(args.len() == 3)
        state.marked = true
        state.cursor = state.cursor.clone() + 1
        if state.marked { return io::print(scan(&rows, state.cursor).to_str()) }
        return io::print("unmarked")
    }
    return io::print(visited(&rows).len().to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-scan.pleb" "$scratch/nested-scan" -l "$root/compiler"
    printf '\n\n\n\n\n' > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan" "$scratch/nested-input")" = 4
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan" "$scratch/nested-input" projected)" = 3
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan" "$scratch/nested-input" projected later)" = 4
    : > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan" "$scratch/nested-input")" = 1

    cat > "$scratch/node-child-count.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1, [offset.clone(), offset.clone()+1]))
            } else if found.value == 0x21 {
                rows.push(("marker", "!", offset.clone(), offset.clone() + 1, []))
            }
        }
    }
    return rows
}

func more_than_one(rows: &Rows, start: int) bool {
    found := false
    for position := 0; position < rows.len(); position = position + 1 {
        if position >= start && rows[position.clone()].4.len() > 1 { found = true }
    }
    return found
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    return io::print(if more_than_one(&rows, args.len() - 1) { "children" } else { "short" })
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/node-child-count.pleb" "$scratch/node-child-count"
    verify_native_image "$scratch/node-child-count"
    printf '%s' '#λ!' > "$scratch/child-count-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-count" "$scratch/child-count-input")" = children
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-count" "$scratch/child-count-input" skip)" = short
    : > "$scratch/child-count-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-count" "$scratch/child-count-input")" = short
    sed 's/rows\[position.clone()\]\.4.len()/rows[position.clone() + 1].4.len()/' \
        "$scratch/node-child-count.pleb" > "$scratch/node-child-count-lookahead.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/node-child-count-lookahead.pleb" \
        "$scratch/node-child-count-lookahead"
    printf '%s' '#' > "$scratch/child-count-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-count-lookahead" "$scratch/child-count-input" skip)" = short
    status=0
    /usr/bin/env -i PATH= "$scratch/node-child-count-lookahead" "$scratch/child-count-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'index or key is out of range'

    cat > "$scratch/node-child-slices.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1, [offset.clone(), offset.clone()+1]))
            } else if found.value == 0x21 {
                rows.push(("marker", "!", offset.clone(), offset.clone() + 1, []))
            }
        }
    }
    return rows
}

func sliced(rows: &Rows, expand: bool, invalid: bool) Rows {
    values := [11]
    result: Rows
    for position := 0; position < rows.len(); position = position + 1 {
        start := if expand.clone() { 0 } else {
            if invalid.clone() { values.len() + 1 } else { values.len() }
        }
        children := values.slice(start, values.len())
        result.push(("slice", "", position.clone(), position.clone() + 1, children))
        values.push(position.clone())
    }
    return result
}

func child_count(rows: &Rows, position: int) int {
    found := rows.get(position)
    if found.is_some { return found.value.4.len() }
    return -1
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    built := sliced(&rows, args.len() == 1, args.len() > 2)
    return io::print(child_count(&built, 1).to_str())
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/node-child-slices.pleb" "$scratch/node-child-slices"
    verify_native_image "$scratch/node-child-slices"
    printf '%s' '##' > "$scratch/child-slice-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-slices" "$scratch/child-slice-input")" = 2
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-slices" "$scratch/child-slice-input" narrow)" = 0
    status=0
    /usr/bin/env -i PATH= "$scratch/node-child-slices" "$scratch/child-slice-input" narrow invalid \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'list slice is out of range'
    : > "$scratch/child-slice-input"
    test "$(/usr/bin/env -i PATH= "$scratch/node-child-slices" "$scratch/child-slice-input" narrow invalid)" = -1

    if [ "$host" = linux ]; then
        child_loop="$scratch/node-child-loop"
        sed '/^func sliced(/,$d' "$scratch/node-child-slices.pleb" > "$child_loop.pleb"
        cat >> "$child_loop.pleb" <<'PLEB'
func has_child(rows: &Rows, position: int, enabled: bool, target: int) bool {
    if !enabled { return false }
    parent := rows.get(position)
    if parent.is_some {
        seen := false
        children := parent.value.4
        for child in children {
            if child == target.clone() { seen = true }
        }
        return seen
    }
    return false
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    found := has_child(&rows, args.len() - 2, args.len() != 3, args.len() - 2)
    return io::print(if found { "child" } else { "absent" })
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$child_loop.pleb" "$child_loop"
        verify_native_image "$child_loop"
        printf '%s' '####' > "$scratch/child-slice-input"
        test "$(/usr/bin/env -i PATH= "$child_loop" "$scratch/child-slice-input")" = absent
        test "$(/usr/bin/env -i PATH= "$child_loop" "$scratch/child-slice-input" first)" = child
        test "$(/usr/bin/env -i PATH= "$child_loop" "$scratch/child-slice-input" skip guard)" = absent
        test "$(/usr/bin/env -i PATH= "$child_loop" "$scratch/child-slice-input" first second third)" = child
        printf '%s' '!#' > "$scratch/child-slice-input"
        test "$(/usr/bin/env -i PATH= "$child_loop" "$scratch/child-slice-input" first)" = absent
    fi

    if [ "$host" = linux ]; then
        branch_budget="$scratch/branch-lowering-budget"
        cat > "$branch_budget.pleb" <<'PLEB'
import std/io
import std/process

func score(value: int) int {
    total := 0
    if value == 1 { total = total + 1 }
    if value == 2 { total = total + 2 }
    if value == 3 { total = total + 3 }
    if value == 4 { total = total + 4 }
    if value == 5 { total = total + 5 }
    if value == 6 { total = total + 6 }
    if value == 7 { total = total + 7 }
    if value == 8 { total = total + 8 }
    if value == 9 { total = total + 9 }
    if value == 10 { total = total + 10 }
    if value == 11 { total = total + 11 }
    if value == 12 { total = total + 12 }
    return total
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    value := args.len()
    return io::print((score(value)).to_str())
}
PLEB
        # The partial evaluator rejected this with its lowering budget. The
        # per-function backend has no such budget and builds it.
        /usr/bin/env -i PATH= "$compiler" "$target" "$branch_budget.pleb" "$branch_budget"
        verify_native_image "$branch_budget"
        test "$(/usr/bin/env -i PATH= "$branch_budget")" = 0
        # Straight-line statements add no paths, so they must not raise the
        # limit enough to admit the same independent conditionals.
        padded_budget="$scratch/padded-lowering-budget"
        {
            printf 'import std/io\nimport std/process\n\nfunc score(value: int) int {\n    total := 0\n'
            count=0
            while [ "$count" -lt 1000 ]; do
                printf '    total = total + 1\n'
                count=$((count + 1))
            done
            count=1
            while [ "$count" -le 12 ]; do
                printf '    if value == %d { total = total + %d }\n' "$count" "$count"
                count=$((count + 1))
            done
            printf '    return total\n}\n\nfunc main() err {\n'
            printf '    args, problem := process::args()\n    if problem != noerr { return problem }\n'
            printf '    return io::print((score(args.len())).to_str())\n}\n'
        } > "$padded_budget.pleb"
        # The partial evaluator rejected this with its lowering budget. The
        # per-function backend has no such budget and builds it.
        /usr/bin/env -i PATH= "$compiler" "$target" "$padded_budget.pleb" "$padded_budget"
        verify_native_image "$padded_budget"
        test "$(/usr/bin/env -i PATH= "$padded_budget")" = 1000

        branch_partition="$scratch/branch-lowering-partition"
        cat > "$branch_partition.pleb" <<'PLEB'
import std/io
import std/process

func lower_half(value: int) int {
    total := 0
    if value == 1 { total = total + 1 }
    if value == 2 { total = total + 2 }
    if value == 3 { total = total + 3 }
    if value == 4 { total = total + 4 }
    if value == 5 { total = total + 5 }
    if value == 6 { total = total + 6 }
    return total
}

func upper_half(value: int) int {
    total := 0
    if value == 7 { total = total + 7 }
    if value == 8 { total = total + 8 }
    if value == 9 { total = total + 9 }
    if value == 10 { total = total + 10 }
    if value == 11 { total = total + 11 }
    if value == 12 { total = total + 12 }
    return total
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    value := args.len()
    return io::print((if value <= 6 { lower_half(value) } else { upper_half(value) }).to_str())
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$branch_partition.pleb" "$branch_partition"
        verify_native_image "$branch_partition"
        test "$(/usr/bin/env -i PATH= "$branch_partition")" = 0
        test "$(/usr/bin/env -i PATH= "$branch_partition" x x x x x x)" = 6
        test "$(/usr/bin/env -i PATH= "$branch_partition" x x x x x x x)" = 7
        test "$(/usr/bin/env -i PATH= "$branch_partition" x x x x x x x x x x x x x)" = 0

        task_stack="$scratch/resolution-task-stack"
        cat > "$task_stack.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, int)

func evaluate(start: int) (str, err) {
    pending: list<Task> = [("visit", start)]
    seen := "done"
    for pending.len() != 0 {
        task := pending[pending.len() - 1].clone()
        pending.pop()
        if task.0 == "visit" {
            if task.1 < 0 { return "", error("negative task") }
            if task.1 > 0 {
                pending.push(("finish", 0))
                pending.push(("mark", task.1))
            }
        } else if task.0 == "finish" && task.1 == 0 {
            seen = "zero"
        } else if task.0 == "mark" && task.1 == 2 {
            seen = "two"
        }
    }
    return seen, noerr
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    output, problem := evaluate(source.len() - 1)
    if problem != noerr { return problem }
    return io::print(output)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_stack.pleb" "$task_stack"
        verify_native_image "$task_stack"
        printf '%s' 'x' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_stack" "$scratch/task-input")" = done
        printf '%s' 'xxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_stack" "$scratch/task-input")" = zero
        : > "$scratch/task-input"
        status=0
        /usr/bin/env -i PATH= "$task_stack" "$scratch/task-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'negative task\n' | cmp - "$scratch/error"

        task_nested="$scratch/resolution-task-stack-nested"
        cat > "$task_nested-helper" <<'PLEB'
func nested(source: str, enabled: bool) (str, err) {
    result := "skipped"
    for index := 0; index < source.len(); index = index + 1 {
        if enabled && index == 0 {
            seen, problem := evaluate(source.len() - 1)
            if problem != noerr { return "", problem }
            result = seen
        }
    }
    return result, noerr
}

PLEB
        awk '
            BEGIN { helper = ARGV[2]; delete ARGV[2] }
            /^func main[(]/ { while ((getline line < helper) > 0) print line }
            { sub(/evaluate[(]source[.]len[(][)] - 1[)]/, "nested(source, args.len() == 1)"); print }
            END { close(helper) }
        ' "$task_stack.pleb" "$task_nested-helper" > "$task_nested.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_nested.pleb" "$task_nested"
        verify_native_image "$task_nested"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_nested" "$scratch/task-input")" = skipped
        printf '%s' 'x' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_nested" "$scratch/task-input")" = done
        printf '%s' 'xxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_nested" "$scratch/task-input")" = zero
        test "$(/usr/bin/env -i PATH= "$task_nested" "$scratch/task-input" skip)" = skipped

        task_nested_repeated="$scratch/resolution-task-stack-nested-repeated"
        sed -e 's/enabled \&\& index == 0/enabled/' \
            -e 's/evaluate(source.len() - 1)/evaluate(index.clone())/' \
            -e 's/result = seen/result = result + "|" + seen/' "$task_nested.pleb" > "$task_nested_repeated.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_nested_repeated.pleb" "$task_nested_repeated"
        verify_native_image "$task_nested_repeated"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_nested_repeated" "$scratch/task-input")" = skipped
        printf '%s' 'xxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_nested_repeated" "$scratch/task-input")" = 'skipped|done|zero|zero'
        test "$(/usr/bin/env -i PATH= "$task_nested_repeated" "$scratch/task-input" skip)" = skipped

        seeded_records="$scratch/nested-seeded-records"
        cat > "$seeded_records.pleb" <<'PLEB'
import std/io
import std/process

type Row = (str, str, int, int)

func collect(source: str) list<Row> {
    rows: list<Row> = [("fixed", "base", 0, 0)]
    bytes := source.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        octet := bytes.get(offset.clone())
        if octet.is_some {
            if octet.value == 0x61 {
                rows.push(("dynamic", "added", offset.clone(), offset + 1))
            }
        }
    }
    return rows
}

func show(source: str, enabled: bool) str {
    seen := "guarded"
    for offset := 0; offset < source.len(); offset = offset + 1 {
        if enabled {
            rows := collect(source.clone())
            seen = seen + "|" + rows[0].1.clone() + ":" + rows[rows.len() - 1].1.clone()
        }
    }
    return seen
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(show(source, args.len() == 1))
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$seeded_records.pleb" "$seeded_records"
        verify_native_image "$seeded_records"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$seeded_records" "$scratch/task-input")" = guarded
        printf '%s' 'b' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$seeded_records" "$scratch/task-input")" = 'guarded|base:base'
        printf '%s' 'ba' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$seeded_records" "$scratch/task-input")" = 'guarded|base:added|base:added'
        test "$(/usr/bin/env -i PATH= "$seeded_records" "$scratch/task-input" skip)" = guarded

        countdown="$scratch/resolution-task-countdown"
        cat > "$countdown.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, int)

func evaluate(start: int) str {
    pending: list<Task> = [("visit", start)]
    seen := ""
    for pending.len() != 0 {
        task := pending[pending.len() - 1].clone()
        pending.pop()
        if task.0 == "visit" {
            if task.1 > 0 {
                pending.push(("visit", task.1 - 1))
                seen = seen + "+"
            } else {
                seen = seen + "!"
            }
        }
    }
    return seen
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(evaluate(source.len() - 2))
}
PLEB
        record_countdown="$scratch/resolution-task-record-countdown"
        sed -e 's/type Task = (str, int)/type Task = (str, str, int, int, int)/' \
            -e 's/("visit", start)/("visit", "", 0, start, 0)/' \
            -e 's/("visit", task.1 - 1)/("visit", "", 0, task.3 - 1, 0)/' \
            -e 's/task.1 > 0/task.3 > 0/' "$countdown.pleb" > "$record_countdown.pleb"
        for program in "$countdown" "$record_countdown"; do
            /usr/bin/env -i PATH= "$compiler" "$target" "$program.pleb" "$program"
            verify_native_image "$program"
            : > "$scratch/task-input"
            test "$(/usr/bin/env -i PATH= "$program" "$scratch/task-input")" = '!'
            printf '%s' 'xxxxx' > "$scratch/task-input"
            test "$(/usr/bin/env -i PATH= "$program" "$scratch/task-input")" = '+++!'
        done
        unchecked_countdown="$scratch/resolution-task-unchecked-countdown"
        sed 's/task.1 > 0/task.1 != 0/' "$countdown.pleb" > "$unchecked_countdown.pleb"
        # The partial evaluator rejected this statically. Ints are now checked
        # at run time, so it builds and still counts down a positive start.
        /usr/bin/env -i PATH= "$compiler" "$target" "$unchecked_countdown.pleb" "$unchecked_countdown"
        verify_native_image "$unchecked_countdown"
        printf '%s' 'xxxxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$unchecked_countdown" "$scratch/task-input")" = '+++!'

        reference_walk="$scratch/reference-walk"
        cat > "$reference_walk.pleb" <<'PLEB'
import std/io
import std/process
import lexer
import signatures

type Node = (str, str, int, int, list<int>)

func collect_nodes(input: str) list<Node> {
    nodes: list<Node> = [
        ("type-name", "int", 0, 1, []),
        ("reference", "&", 1, 2, [0]),
        ("type-arguments", "list", 2, 3, [1]),
        ("function-result", "func", 3, 4, [1, 2]),
        ("type-name", "loan", 4, 5, []),
        ("reference", "&", 5, 6, [1]),
        ("type-arguments", "(", 6, 7, [0, 0, 1, 0]),
        ("type-name", "forward", 7, 8, []),
        ("type-arguments", "(", 8, 9, [0, 0, 0, 0]),
    ]
    bytes := input.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        octet := lexer::at(&bytes, offset.clone())
        if octet == 0x61 {
            nodes.push(("type-arguments", "list", offset.clone(), offset + 1, [0, 1, 0]))
        } else if octet == 0x72 {
            nodes.push(("reference", "&", offset.clone(), offset + 1, [0]))
        } else if octet == 0x6e {
            nodes.push(("reference", "&", offset.clone(), offset + 1, [1]))
        } else if octet == 0x6c {
            nodes.push(("type-name", "loan", offset.clone(), offset + 1, []))
        } else if octet == 0x66 {
            nodes.push(("type-name", "forward", offset.clone(), offset + 1, []))
        } else {
            nodes.push(("type-arguments", "func", offset.clone(), offset + 1, [5, 1, 2]))
        }
    }
    return nodes
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    nodes := collect_nodes(input.clone())
    aliases: map<str, int>
    bytes := input.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        octet := lexer::at(&bytes, offset.clone())
        if octet == 0x61 { aliases.put("loan", 1) }
        else { aliases.put("forward", 4) }
    }
    if signatures::has_stored_reference(&nodes, nodes.len() - 1, &aliases, args.len() != 1) {
        return io::print("stored")
    }
    return io::print("clear")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$reference_walk.pleb" "$reference_walk" -l "$root/compiler"
        verify_native_image "$reference_walk"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input")" = clear
        printf '%s' 'ar' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input")" = stored
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input" allow)" = clear
        printf '%s' 'n' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input" allow)" = stored
        printf '%s' 'alf' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input")" = stored
        printf '%s' 'x' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$reference_walk" "$scratch/task-input")" = clear

        task_map="$scratch/resolution-task-map"
        cat > "$task_map.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, int)

func values(source: str) map<str, int> {
    marker := source.bytes()
    result: map<str, int>
    for i := 0; i < marker.len(); i = i + 1 {
        value := marker.get(i.clone())
        if value.is_some {
            if value.value == 0x2b { result.put("alias", i.clone()) }
            else if value.value == 0x2d { result.put("alias", -1) }
            else if value.value == 0x30 { result.put("zero", 0) }
        }
    }
    return result
}

func evaluate(start: int, table: &map<str, int>, key: str) (str, err) {
    pending: list<Task> = [("visit", start)]
    result := "empty"
    for pending.len() != 0 {
        task := pending[pending.len() - 1].clone()
        pending.pop()
        if task.0 == "visit" {
            if task.1 < 0 { return "", error("negative input length") }
            selected := table.get(key.clone())
            if selected.is_some { pending.push(("found", selected.value)) }
        } else if task.0 == "found" {
            if task.1 < 0 { result = "negative" }
            else if task.1 == 0 { result = "zero" }
            else { result = "positive" }
        }
    }
    return result, noerr
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    table := values(source.clone())
    if !table.get("alias").is_some { return io::print("no alias") }
    selected := if args.len() == 2 { table } else { map<str, int>{} }
    result, problem := evaluate(source.len() - 1, &selected, args[1].clone())
    if problem != noerr { return problem }
    return io::print(result)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_map.pleb" "$task_map"
        verify_native_image "$task_map"
        printf '%s' '+-0' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" alias)" = negative
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" zero)" = zero
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" absent)" = empty
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" alias disabled)" = empty
        printf '%s' '-++' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" alias)" = positive
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_map" "$scratch/task-input" alias)" = 'no alias'

        task_predicate="$scratch/resolution-task-map-predicate"
        sed -e 's/selected := if args.len() == 2 { table } else { map<str, int>{} }/selected := table/' \
            -e 's/if selected.is_some { pending.push(("found", selected.value)) }/if selected.is_some {\
                if selected.value != 0 { pending.push(("found", selected.value)) }\
                else if 0 == selected.value { result = "zero lookup" }\
            }/' "$task_map.pleb" > "$task_predicate.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_predicate.pleb" "$task_predicate"
        verify_native_image "$task_predicate"
        printf '%s' '+-0' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_predicate" "$scratch/task-input" alias)" = negative
        test "$(/usr/bin/env -i PATH= "$task_predicate" "$scratch/task-input" zero)" = 'zero lookup'
        test "$(/usr/bin/env -i PATH= "$task_predicate" "$scratch/task-input" absent)" = empty

        task_peek="$scratch/resolution-task-stack-peek"
        cat > "$task_peek.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, int)

func evaluate(start: int) (str, err) {
    pending: list<Task> = [("earlier", start), ("current", 0)]
    result := "unseen"
    for pending.len() != 0 {
        task := pending[pending.len() - 1].clone()
        pending.pop()
        if task.0 == "current" {
            earlier := pending[pending.len() - 1].1.clone()
            if earlier < 0 { result = "negative" }
            else if earlier == 0 { result = "zero" }
            else { result = "positive" }
            pending.pop()
        }
    }
    return result, noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    answer, problem := evaluate(source.len() - 1)
    if problem != noerr { return problem }
    return io::print(answer)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_peek.pleb" "$task_peek"
        verify_native_image "$task_peek"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_peek" "$scratch/task-input")" = negative
        printf '%s' 'x' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_peek" "$scratch/task-input")" = zero
        printf '%s' 'λ' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_peek" "$scratch/task-input")" = positive
        task_single="$scratch/resolution-task-stack-single"
        sed 's/\[("earlier", start), ("current", 0)\]/[("current", start)]/' "$task_peek.pleb" > "$task_single.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_single.pleb" "$task_single"
        verify_native_image "$task_single"
        status=0
        /usr/bin/env -i PATH= "$task_single" "$scratch/task-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"

        task_advance="$scratch/resolution-task-stack-advance"
        cat > "$task_advance.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, int)

func evaluate(start: int) (str, err) {
    pending: list<Task> = [("earlier", start), ("current", 0)]
    result := "unseen"
    for pending.len() != 0 {
        task := pending[pending.len() - 1].clone()
        pending.pop()
        if task.0 == "current" {
            earlier := pending[pending.len() - 1].1.clone()
            pending.pop()
            if earlier < 3 { pending.push(("advanced", earlier + 1)) }
        } else if task.0 == "advanced" {
            if task.1 == 0 { result = "zero" }
            else if task.1 < 3 { result = "below" }
            else { result = "boundary" }
        }
    }
    return result, noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    answer, problem := evaluate(source.len() - 1)
    if problem != noerr { return problem }
    return io::print(answer)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_advance.pleb" "$task_advance"
        verify_native_image "$task_advance"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_advance" "$scratch/task-input")" = zero
        printf '%s' 'xxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_advance" "$scratch/task-input")" = boundary
        printf '%s' 'xxxx' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_advance" "$scratch/task-input")" = unseen

        task_growth="$scratch/resolution-task-stack-growth"
        sed -e 's/evaluate(source.len() - 1)/evaluate(source.len() + 1)/' \
            -e '/pending.push(("finish", 0))/a\
                pending.push(("filler", 0))\
                pending.push(("filler", 0))\
                pending.push(("filler", 0))' "$task_stack.pleb" > "$task_growth.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$task_growth.pleb" "$task_growth"
        verify_native_image "$task_growth"
        : > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_growth" "$scratch/task-input")" = zero
        printf '%s' 'λ' > "$scratch/task-input"
        test "$(/usr/bin/env -i PATH= "$task_growth" "$scratch/task-input")" = zero
    fi

    cat > "$scratch/record-map-keys.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1, [offset.clone(), offset.clone()+1]))
            } else if found.value == 0x21 {
                rows.push(("marker", "!", offset.clone(), offset.clone() + 1, []))
            }
        }
    }
    return rows
}

func has_duplicate(rows: &Rows, start: int) bool {
    names: map<str, str>
    repeated := false
    for position := 0; position < rows.len(); position = position + 1 {
        if position >= start.clone() {
            name := rows[position.clone()].1.clone()
            if names.get(name.clone()).is_some { repeated = true }
            names.put(name, "")
        }
    }
    return repeated
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    return io::print(if has_duplicate(&rows, args.len() - 1) { "repeat" } else { "unique" })
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-map-keys.pleb" "$scratch/record-map-keys"
    verify_native_image "$scratch/record-map-keys"
    printf '%s' '#λ!#' > "$scratch/record-map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-map-keys" "$scratch/record-map-input")" = repeat
    test "$(/usr/bin/env -i PATH= "$scratch/record-map-keys" "$scratch/record-map-input" skip)" = unique
    printf '%s' '#!' > "$scratch/record-map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-map-keys" "$scratch/record-map-input")" = unique
    : > "$scratch/record-map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-map-keys" "$scratch/record-map-input")" = unique
    sed 's/rows\[position.clone()\]\.1.clone()/rows[position.clone() + 1].1.clone()/' \
        "$scratch/record-map-keys.pleb" > "$scratch/record-map-key-lookahead.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-map-key-lookahead.pleb" \
        "$scratch/record-map-key-lookahead"
    printf '%s' '#' > "$scratch/record-map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-map-key-lookahead" "$scratch/record-map-input" skip)" = unique
    status=0
    /usr/bin/env -i PATH= "$scratch/record-map-key-lookahead" "$scratch/record-map-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'index or key is out of range'

    if [ "$host" = linux ]; then
        sed -e 's/"marker", "!"/"marker", "#\/λ\/leaf"/' \
            -e 's/names.get(name.clone())/names.get(name.split("\/")[0])/' \
            "$scratch/record-map-keys.pleb" > "$scratch/record-map-split-key.pleb"
        split_key="$scratch/record-map-split-key"
        /usr/bin/env -i PATH= "$compiler" "$target" "$split_key.pleb" "$split_key"
        verify_native_image "$split_key"
        printf '%s' '#!' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$split_key" "$scratch/record-map-input")" = repeat
        test "$(/usr/bin/env -i PATH= "$split_key" "$scratch/record-map-input" skip)" = unique
        printf '%s' '!#' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$split_key" "$scratch/record-map-input")" = unique
        : > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$split_key" "$scratch/record-map-input")" = unique

        sed -e 's/"marker", "!"/"marker", "λ\/prefix\/#"/' \
            -e 's/if names.get(name.clone())/parts := name.split("\/")\
            alias := parts[parts.len() - 1]\
            if names.get(alias.clone())/' \
            -e 's/names.put(name, "")/names.put(alias, "")/' \
            "$scratch/record-map-keys.pleb" > "$scratch/record-map-last-alias.pleb"
        last_alias="$scratch/record-map-last-alias"
        /usr/bin/env -i PATH= "$compiler" "$target" "$last_alias.pleb" "$last_alias"
        verify_native_image "$last_alias"
        for keys in '#!' '!#'; do
            printf '%s' "$keys" > "$scratch/record-map-input"
            test "$(/usr/bin/env -i PATH= "$last_alias" "$scratch/record-map-input")" = repeat
            test "$(/usr/bin/env -i PATH= "$last_alias" "$scratch/record-map-input" skip)" = unique
        done

        annotations="$scratch/record-map-annotations"
        cat > "$annotations.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    rows: Rows
    bytes := source.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x2b {
                rows.push(("annotation", "positive", 1, offset.clone(), []))
            } else if found.value == 0x2d {
                rows.push(("annotation", "negative", -1, offset.clone(), []))
            } else if found.value == 0x2a {
                rows.push(("annotation", "replaced λ", -1, offset.clone(), []))
            } else if found.value == 0x3d {
                rows.push(("annotation", "", 0, offset.clone(), []))
            } else if found.value == 0x21 {
                rows.push(("halt", "", 0, offset.clone(), []))
            } else if found.value == 0x3f {
                rows.push(("cancel", "", 0, offset.clone(), []))
            } else if found.value == 0x3c {
                rows.push(("annotation", "lower", -9223372036854775807 - 1, offset.clone(), []))
            } else if found.value == 0x3e {
                rows.push(("annotation", "upper", 9223372036854775807, offset.clone(), []))
            }
        }
    }
    return rows
}

func annotations(rows: &Rows) (map<int, str>, map<int, str>, err) {
    labels := map<int, str>{-1: "fallback", 9223372036854775807: "ceiling"}
    unchanged: map<int, str>
    for row in rows.clone() {
        if row.0 == "halt" {
            labels.put(-1, "sentinel")
            return labels, unchanged, error("halted")
        }
        if row.0 == "cancel" { return labels, unchanged, error("cancelled") }
        labels.put(row.2.clone(), row.1)
    }
    return labels, unchanged, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    labels, invariant, failure := annotations(&rows)
    key := if args.len() == 3 { -9223372036854775807 - 1 } else {
        if args.len() == 4 { 9223372036854775807 } else { args.len() - 2 }
    }
    label := labels.get(key)
    if failure != noerr {
        if invariant.get(0).is_some { return error("expected an empty map") }
        if label.is_some { return io::print(failure.to_str() + "|" + label.value) }
        return io::print(failure.to_str() + "|missing")
    }
    if label.is_some { return io::print("found|" + label.value) }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$annotations.pleb" "$annotations"
        verify_native_image "$annotations"
        printf '%s' '-*=' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input")" = 'found|replaced λ'
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" zero)" = 'found|'
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" first second)" = missing
        printf '%s' '<>' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input")" = 'found|fallback'
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" first second)" = 'found|lower'
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" first second third)" = 'found|upper'
        : > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" first second third)" = 'found|ceiling'
        printf '%s' '-*!+' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input")" = 'halted|sentinel'
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" zero)" = 'halted|missing'
        printf '%s' '-*?+' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input")" = 'cancelled|replaced λ'
        printf '%s' '?-' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input")" = 'cancelled|fallback'
        printf '%s' '=?-' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$annotations" "$scratch/record-map-input" zero)" = 'cancelled|'

        populated_invariant="$scratch/record-map-populated-invariant"
        sed -e '/^    unchanged: map<int, str>$/a\
    unchanged.put(0, "invariant")' \
            -e 's/if invariant.get(0).is_some { return error("expected an empty map") }/if !invariant.get(0).is_some { return error("missing invariant map value") }/' \
            "$annotations.pleb" > "$populated_invariant.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$populated_invariant.pleb" "$populated_invariant"
        verify_native_image "$populated_invariant"
        printf '%s' '-*!+' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$populated_invariant" "$scratch/record-map-input")" = 'halted|sentinel'
        printf '%s' '-*?+' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$populated_invariant" "$scratch/record-map-input")" = 'cancelled|replaced λ'

        conditional_map="$scratch/conditional-int-map"
        cat > "$conditional_map.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    rows: Rows
    bytes := source.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x2b {
                rows.push(("annotation", "positive", 1, offset.clone(), []))
            } else if found.value == 0x2d {
                rows.push(("annotation", "negative", -1, offset.clone(), []))
            } else if found.value == 0x2a {
                rows.push(("annotation", "replaced λ", -1, offset.clone(), []))
            } else if found.value == 0x21 {
                rows.push(("fail", "halted", 0, offset.clone(), []))
            } else if found.value == 0x3d {
                rows.push(("annotation", "", 0, offset.clone(), []))
            }
        }
    }
    return rows
}

func annotations(rows: &Rows) map<int, str> {
    labels: map<int, str>
    for row in rows.clone() { labels.put(row.2.clone(), row.1) }
    return labels
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    labels := if args.len() >= 2 { annotations(&rows) } else { map<int, str>{} }
    label := labels.get(args.len() - 2)
    if label.is_some { return io::print(label.value) }
    return io::print("absent")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$conditional_map.pleb" "$conditional_map"
        verify_native_image "$conditional_map"
        printf '%s' '+' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$conditional_map" "$scratch/record-map-input")" = absent
        test "$(/usr/bin/env -i PATH= "$conditional_map" "$scratch/record-map-input" first second)" = positive

        fallible_map_key="$scratch/conditional-int-map-key"
        sed 's/labels.get(args.len() - 2)/labels.get(rows[args.len() - 2].2.clone())/' \
            "$conditional_map.pleb" > "$fallible_map_key.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$fallible_map_key.pleb" "$fallible_map_key"
        verify_native_image "$fallible_map_key"
        status=0
        /usr/bin/env -i PATH= "$fallible_map_key" "$scratch/record-map-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
        test "$(/usr/bin/env -i PATH= "$fallible_map_key" "$scratch/record-map-input" first)" = positive

        signatures="$scratch/record-map-signatures"
        cat > "$signatures.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>
type Signature = (list<(str, str)>, str, bool)

func declarations(source: str) Rows {
    rows: Rows
    bytes := source.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x61 {
                rows.push(("int", "alpha", 1, offset.clone(), []))
            } else if found.value == 0x62 {
                rows.push(("str", "beta", 0, offset.clone(), []))
            } else if found.value == 0x41 {
                rows.push(("list<int>", "alpha", 0, offset.clone(), []))
            } else if found.value == 0x42 {
                rows.push(("", "beta", 1, offset.clone(), []))
            }
        }
    }
    return rows
}

func parameters(rows: &Rows) list<(str, str)> {
    parameters: list<(str, str)>
    for row in rows.clone() {
        if row.2 == 1 { parameters.push((row.1, row.0)) }
    }
    return parameters
}

func signatures(rows: &Rows, parameters: &list<(str, str)>) map<str, Signature> {
    signatures: map<str, Signature>
    for row in rows.clone() {
        signatures.put(row.1, (parameters.clone(), row.0, row.2 == 1))
    }
    return signatures
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := declarations(input)
    arguments := parameters(&rows)
    result := signatures(&rows, &arguments)
    found := result.get(args[1].clone())
    if found.is_some {
        signature := found.value
        if args.len() > 2 {
            param := signature.0[args.len() - 4]
            return io::print(param.0 + "|" + param.1)
        }
        if signature.2 { return io::print("public|" + signature.1 + "|" + signature.0.len().to_str()) }
        return io::print("private|" + signature.1 + "|" + signature.0.len().to_str())
    }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$signatures.pleb" "$signatures"
        verify_native_image "$signatures"
        printf '%s' 'bABa' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" alpha)" = 'public|int|2'
        test "$(/usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" beta)" = 'public||2'
        test "$(/usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" unknown negative)" = missing
        test "$(/usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" alpha first 0)" = 'beta|'
        test "$(/usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" alpha second 1 1)" = 'alpha|int'

        status=0
        /usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" alpha negative \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"

        status=0
        /usr/bin/env -i PATH= "$signatures" "$scratch/record-map-input" alpha too many argument flags \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
        conditional_parameters="$scratch/record-map-conditional-parameters"
        sed 's/        signatures.put(row.1, (parameters.clone(), row.0, row.2 == 1))/        args: list<(str,str)> = if row.2 == 1 { parameters.clone() } else { [] }\
        signatures.put(row.1, (args, row.0, row.2 == 1))/' \
            "$signatures.pleb" > "$conditional_parameters.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$conditional_parameters.pleb" "$conditional_parameters"
        verify_native_image "$conditional_parameters"
        printf '%s' 'ab' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$conditional_parameters" "$scratch/record-map-input" alpha)" = 'public|int|1'
        test "$(/usr/bin/env -i PATH= "$conditional_parameters" "$scratch/record-map-input" beta)" = 'private|str|0'
        test "$(/usr/bin/env -i PATH= "$conditional_parameters" "$scratch/record-map-input" alpha first 0)" = 'alpha|int'
        status=0
        /usr/bin/env -i PATH= "$conditional_parameters" "$scratch/record-map-input" beta first 0 \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
        fixed_parameters="$scratch/record-map-fixed-parameters"
        sed 's/        signatures.put(row.1, (parameters.clone(), row.0, row.2 == 1))/        signatures.put(row.1, ([("fixed", "int")], row.0, row.2 == 1))/' \
            "$signatures.pleb" > "$fixed_parameters.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$fixed_parameters.pleb" "$fixed_parameters"
        verify_native_image "$fixed_parameters"
        test "$(/usr/bin/env -i PATH= "$fixed_parameters" "$scratch/record-map-input" beta)" = 'private|str|1'
        test "$(/usr/bin/env -i PATH= "$fixed_parameters" "$scratch/record-map-input" alpha first 0)" = 'fixed|int'

        signature_snapshots="$scratch/record-map-signature-snapshots"
        sed 's/        signatures.put(row.1, (parameters.clone(), row.0, row.2 == 1))/        signatures.put(row.1.clone(), ([(row.1.clone(), row.0.clone())], row.0, row.2 == 1))/' \
            "$signatures.pleb" > "$signature_snapshots.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$signature_snapshots.pleb" "$signature_snapshots"
        verify_native_image "$signature_snapshots"
        printf '%s' 'ab' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$signature_snapshots" "$scratch/record-map-input" alpha first 0)" = 'alpha|int'
        test "$(/usr/bin/env -i PATH= "$signature_snapshots" "$scratch/record-map-input" beta first 0)" = 'beta|str'
        printf '%s' 'aAb' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$signature_snapshots" "$scratch/record-map-input" alpha first 0)" = 'alpha|list<int>'
        test "$(/usr/bin/env -i PATH= "$signature_snapshots" "$scratch/record-map-input" beta first 0)" = 'beta|str'
        signature_presence="$scratch/record-map-signature-presence"
        awk '
            /^func main[(]/ { main = 1 }
            main && /^    result := signatures[(]/ {
                print "    result := if args.len() > 2 { signatures(&rows, &arguments) } else { map<str, Signature>{} }"
                next
            }
            main && /^    if found.is_some [{]/ {
                print "    if found.is_some { return io::print(\"present\") }"
                print "    return io::print(\"absent\")"
                print "}"
                exit
            }
            { print }
        ' "$signatures.pleb" > "$signature_presence.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$signature_presence.pleb" "$signature_presence"
        verify_native_image "$signature_presence"
        test "$(/usr/bin/env -i PATH= "$signature_presence" "$scratch/record-map-input" alpha)" = absent
        test "$(/usr/bin/env -i PATH= "$signature_presence" "$scratch/record-map-input" alpha select)" = present
        status=0
        /usr/bin/env -i PATH= "$signature_presence" "$scratch/record-map-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"

        argument_membership="$scratch/argument-string-membership"
        cat > "$argument_membership.pleb" <<'PLEB'
import std/io
import std/process

func collect(args: &list<str>, start: int) list<str> {
    names: list<str>
    for index := start; index < args.len(); index = index + 1 {
        names.push(args[index.clone()].clone())
    }
    return names
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    names := collect(&args, 1)
    if names.contains(args[0].clone()) { return io::print("present") }
    return io::print("absent")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$argument_membership.pleb" "$argument_membership"
        verify_native_image "$argument_membership"
        test "$(/usr/bin/env -i PATH= "$argument_membership" λ alpha λ)" = present
        test "$(/usr/bin/env -i PATH= "$argument_membership" alpha alphabet)" = absent
        test "$(/usr/bin/env -i PATH= "$argument_membership" '' '')" = present
        status=0
        /usr/bin/env -i PATH= "$argument_membership" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"

        record_membership="$scratch/record-string-membership"
        cat > "$record_membership.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    rows: Rows
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        found := bytes.get(index.clone())
        if found.is_some {
            if found.value == 0x61 { rows.push(("name", "alpha", 0, index.clone(), [])) }
            else if found.value == 0x62 { rows.push(("name", "λ", 1, index.clone(), [])) }
            else if found.value == 0x65 { rows.push(("name", "", 2, index.clone(), [])) }
        }
    }
    return rows
}

func members(rows: &Rows) list<str> {
    names: list<str>
    for row in rows.clone() { names.push(row.1) }
    return names
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source)
    names := members(&rows)
    if names.contains(args[1].clone()) { return io::print("present") }
    return io::print("absent")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$record_membership.pleb" "$record_membership"
        verify_native_image "$record_membership"
        printf '%s' 'bae' > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$record_membership" "$scratch/record-map-input" λ)" = present
        test "$(/usr/bin/env -i PATH= "$record_membership" "$scratch/record-map-input" al)" = absent
        test "$(/usr/bin/env -i PATH= "$record_membership" "$scratch/record-map-input" '')" = present
        : > "$scratch/record-map-input"
        test "$(/usr/bin/env -i PATH= "$record_membership" "$scratch/record-map-input" '')" = absent
    fi

    cat > "$scratch/record-text-join.pleb" <<'PLEB'
import std/io
import std/process

type Rows = list<(str, str, int, int, list<int>)>

func collect(source: str) Rows {
    bytes := source.bytes()
    rows: Rows
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        found := bytes.get(offset.clone())
        if found.is_some {
            if found.value == 0x23 {
                rows.push(("marker", "#", offset.clone(), offset.clone() + 1, [offset.clone(), offset.clone()+1]))
            } else if found.value == 0x21 {
                rows.push(("marker", "!", offset.clone(), offset.clone() + 1, []))
            }
        }
    }
    return rows
}

func decorate(rows: &Rows, prefix: str) Rows {
    result: Rows
    for position := 0; position < rows.len(); position = position + 1 {
        spelling := prefix.clone() + rows[position.clone()].1.clone()
        result.push(("decorated", spelling, position.clone(), position.clone() + 1, []))
    }
    return result
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := collect(source.clone())
    prefix := if args.len() > 1 { "::" } else { "." }
    decorated := decorate(&rows, prefix)
    first := decorated.get(0)
    if first.is_some { return io::print(first.value.1.clone() + "|" + source) }
    return io::print("empty|" + source)
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-text-join.pleb" "$scratch/record-text-join"
    verify_native_image "$scratch/record-text-join"
    printf '%s' 'λ!#' > "$scratch/record-text-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-text-join" "$scratch/record-text-input")" = '.!|λ!#'
    test "$(/usr/bin/env -i PATH= "$scratch/record-text-join" "$scratch/record-text-input" prefix)" = '::!|λ!#'
    : > "$scratch/record-text-input"
    test "$(/usr/bin/env -i PATH= "$scratch/record-text-join" "$scratch/record-text-input")" = 'empty|'
    sed 's/rows\[position.clone()\]\.1.clone()/rows[position.clone() + 1].1.clone()/' \
        "$scratch/record-text-join.pleb" > "$scratch/record-text-lookahead.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/record-text-lookahead.pleb" \
        "$scratch/record-text-lookahead"
    printf '%s' '#' > "$scratch/record-text-input"
    status=0
    /usr/bin/env -i PATH= "$scratch/record-text-lookahead" "$scratch/record-text-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'index or key is out of range'

    cat > "$scratch/nested-scan-guard.pleb" <<'PLEB'
import std/io
import std/process
import manifest

func scan(rows: &list<(int, int)>, start: int) int {
    cursor := start
    for cursor < rows.len() {
        if rows[cursor.clone() + 1].0 >= 3 { break }
        cursor = cursor + 1
    }
    return cursor
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    if !(args.len() > 1 && scan(&rows, 0) == 2) {
        return io::print("skip")
    }
    return io::print("scanned")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-scan-guard.pleb" "$scratch/nested-scan-guard" -l "$root/compiler"
    verify_native_image "$scratch/nested-scan-guard"
    printf '\n\n\n\n\n' > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan-guard" "$scratch/nested-input")" = skip
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan-guard" "$scratch/nested-input" enable)" = scanned
    : > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-scan-guard" "$scratch/nested-input")" = skip
    status=0
    /usr/bin/env -i PATH= "$scratch/nested-scan-guard" "$scratch/nested-input" enable > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'index or key is out of range'

    cat > "$scratch/nested-scan-inline.pleb" <<'PLEB'
import std/io
import std/process

func collect(source: str, consume: bool) (list<int>, bool) {
    bytes := source.bytes()
    offsets: list<int>
    outer := 0
    marked := false
    for outer < bytes.len() {
        offsets.push(outer.clone())
        if consume {
            inner := 0
            for inner < bytes.len() {
                next := bytes.get(inner.clone())
                if next.is_some {
                    if next.value == 0x23 { marked = true }
                }
                inner = inner + 1
            }
        }
        outer = outer + 1
    }
    return offsets, marked
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, problem := io::read_file(args[0].clone())
    if problem != noerr { return problem }
    offsets, marked := collect(source, args.len() > 1)
    prefix := if marked { "tagged:" } else { "plain:" }
    return io::print(prefix + offsets.len().to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-scan-inline.pleb" "$scratch/nested-scan-inline"
    verify_native_image "$scratch/nested-scan-inline"
    printf '%s' 'λ#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-inline" "$scratch/nested-input")" = 'plain:3'
    test "$(/usr/bin/env -i "$scratch/nested-scan-inline" "$scratch/nested-input" enable)" = 'tagged:3'
    : > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-inline" "$scratch/nested-input" enable)" = 'plain:0'

    cat > "$scratch/nested-scan-state.pleb" <<'PLEB'
import std/io
import std/process

func tagged(bytes: &list<byte>) bool {
    cursor := 0
    found := false
    for cursor < bytes.len() {
        next := bytes.get(cursor.clone())
        if next.is_some {
            if next.value == 0x23 { found = true }
        }
        cursor = cursor + 1
    }
    return found
}

func tagged_view(source: str) bool {
    available := source.slice(2, source.len()).bytes()
    return tagged(&available)
}

func scan(source: str, consume: bool) bool {
    bytes := source.bytes()
    cursor := 0
    seen := false
    for cursor < bytes.len() {
        if consume && tagged_view(source.clone()) { seen = true }
        cursor = cursor + 1
    }
    return seen
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    input, problem := io::read_file(args[0].clone())
    if problem != noerr { return problem }
    found := scan(input, args.len() > 1)
    return io::print(if found { "tagged" } else { "plain" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-scan-state.pleb" "$scratch/nested-scan-state"
    verify_native_image "$scratch/nested-scan-state"
    printf '%s' 'λ#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-state" "$scratch/nested-input")" = plain
    test "$(/usr/bin/env -i "$scratch/nested-scan-state" "$scratch/nested-input" enable)" = tagged
    : > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-state" "$scratch/nested-input" enable)" = plain
    printf '%s' 'Aλ' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-state" "$scratch/nested-input")" = plain
    status=0
    /usr/bin/env -i "$scratch/nested-scan-state" "$scratch/nested-input" enable \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'

    sed 's/found := scan(input, args.len() > 1)/found := cascade(input, args.len() > 1, args.len() > 2)/' \
        "$scratch/nested-scan-state.pleb" > "$scratch/nested-three.pleb"
    cat >> "$scratch/nested-three.pleb" <<'PLEB'

func cascade(source: str, enabled: bool, consume: bool) bool {
    bytes := source.bytes()
    cursor := 0
    found := false
    for cursor < bytes.len() {
        if enabled.clone() && scan(source.clone(), consume.clone()) { found = true }
        cursor = cursor + 1
    }
    return found
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-three.pleb" "$scratch/nested-three"
    verify_native_image "$scratch/nested-three"
    printf '%s' 'λ#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input")" = plain
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input" outer)" = plain
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input" outer inner)" = tagged
    : > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input" outer inner)" = plain
    printf '%s' 'Aλ' > "$scratch/nested-input"
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input")" = plain
    test "$(/usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input" outer)" = plain
    status=0
    /usr/bin/env -i PATH= "$scratch/nested-three" "$scratch/nested-input" outer inner \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'

    cat > "$scratch/nested-scan-operands.pleb" <<'PLEB'
import std/io
import std/process

func carries(source: str, marker: byte) bool {
    bytes := source.bytes()
    cursor := 0
    found := false
    for cursor < bytes.len() {
        next := bytes.get(cursor.clone())
        if next.is_some {
            if next.value == marker { found = true }
        }
        cursor = cursor + 1
    }
    return found
}

func classify(source: str, enabled: bool, lazy: bool) bool {
    bytes := source.bytes()
    cursor := 0
    marked := false
    for cursor < bytes.len() {
        if enabled {
            if lazy {
                if carries(source.clone(), 0x23) && !carries(source.slice(2, source.len()), 0x21) {
                    marked = true
                }
            } else if carries(source.clone(), 0x23) != carries(source.clone(), 0x21) {
                marked = true
            }
        }
        cursor = cursor + 1
    }
    return marked
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, problem := io::read_file(args[0].clone())
    if problem != noerr { return problem }
    return io::print(if classify(source, args.len() > 1, args.len() > 2) { "marked" } else { "plain" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-scan-operands.pleb" "$scratch/nested-scan-operands"
    verify_native_image "$scratch/nested-scan-operands"
    printf '%s' '#!' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input" enable)" = plain
    test "$(/usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input" enable lazy)" = marked
    printf '%s' '#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input")" = plain
    test "$(/usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input" enable)" = marked
    status=0
    /usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input" enable lazy \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'string slice is outside UTF-8 boundaries'
    printf '%s' 'Aλ' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-scan-operands" "$scratch/nested-input" enable lazy)" = plain

    cat > "$scratch/nested-returning-scan.pleb" <<'PLEB'
import std/io
import std/process

func scan(source: str) (bool, err) {
    bytes := source.bytes()
    cursor := 0
    marker := false
    for cursor < bytes.len() {
        item := bytes.get(cursor.clone())
        if item.is_some {
            if item.value == 0x21 { return false, error("unexpected bang at %d", cursor.clone()) }
            if item.value == 0x23 { marker = true }
        }
        cursor = cursor + 1
    }
    return marker, noerr
}

func inspect(source: str, enabled: bool) (bool, err) {
    bytes := source.bytes()
    cursor := 0
    marker := false
    for cursor < bytes.len() {
        if enabled {
            item := bytes.get(cursor.clone())
            if item.is_some {
                if item.value == 0x3a {
                    found, problem := scan(source.slice(cursor.clone() + 1, source.len()))
                    if problem != noerr { return false, problem }
                    if found { marker = true }
                }
            }
        }
        cursor = cursor + 1
    }
    return marker, noerr
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, problem := io::read_file(args[0].clone())
    if problem != noerr { return problem }
    seen, checking := inspect(source, args.len() > 1)
    if checking != noerr { return checking }
    return io::print(if seen { "marked" } else { "plain" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-returning-scan.pleb" "$scratch/nested-returning-scan"
    verify_native_image "$scratch/nested-returning-scan"
    printf '%s' ':' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-returning-scan" "$scratch/nested-input" enable)" = plain
    printf '%s' ':#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-returning-scan" "$scratch/nested-input" enable)" = marked
    printf '%s' 'abc: x!#' > "$scratch/nested-input"
    test "$(/usr/bin/env -i "$scratch/nested-returning-scan" "$scratch/nested-input")" = plain
    status=0
    /usr/bin/env -i "$scratch/nested-returning-scan" "$scratch/nested-input" enable \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'unexpected bang at 2'

    cat > "$scratch/call-fields.pleb" <<'PLEB'
import std/io
import std/process
import lexer
struct Scan {
    cursor: int,
    bytes: list<byte>,
    marked: bool,
}
func step(scan: &mut Scan) {
    scan.cursor = scan.cursor.clone() + 1
}
func summarize(bytes: list<byte>) str {
    scan := Scan{cursor: 0, bytes: bytes, marked: false}
    for scan.cursor < scan.bytes.len() {
        if lexer::at(&scan.bytes, scan.cursor.clone()) == 0x23 { scan.marked = true }
        step(&mut scan)
    }
    if scan.marked { return "marked:" + scan.cursor.to_str() }
    return "plain:" + scan.cursor.to_str()
}
func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    return io::print(summarize(source.bytes()))
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/call-fields.pleb" "$scratch/call-fields" -l "$root/compiler"
    verify_native_image "$scratch/call-fields"
    printf '%s' 'λ##' > "$scratch/fields-input"
    test "$(/usr/bin/env -i PATH= "$scratch/call-fields" "$scratch/fields-input")" = 'marked:4'
    : > "$scratch/fields-input"
    test "$(/usr/bin/env -i PATH= "$scratch/call-fields" "$scratch/fields-input")" = 'plain:0'

    cat > "$scratch/quoted-probe.pleb" <<'PLEB'
import std/io
import std/process
import manifest
func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    value, problem := manifest::read_string(source)
    if problem != noerr { return problem }
    return io::print(value)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/quoted-probe.pleb" "$scratch/quoted-probe" -l "$root/compiler"
    verify_native_image "$scratch/quoted-probe"
    printf '%s' '"a\"λ"' > "$scratch/quoted-input"
    test "$(/usr/bin/env -i PATH= "$scratch/quoted-probe" "$scratch/quoted-input")" = 'a"λ'
    printf '%s' '""' > "$scratch/quoted-input"
    /usr/bin/env -i PATH= "$scratch/quoted-probe" "$scratch/quoted-input" > "$scratch/out"
    printf '\n' | cmp - "$scratch/out"
    printf '%s' '"a\q"' > "$scratch/quoted-input"
    if /usr/bin/env -i PATH= "$scratch/quoted-probe" "$scratch/quoted-input" > "$scratch/out" 2> "$scratch/error"; then
        printf 'native decoder accepted an unsupported escape\n' >&2
        exit 1
    fi
    test "$(cat "$scratch/error")" = 'unsupported escape in a manifest path or name'

    cat > "$scratch/nested-file-view.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    outer := source.slice(1, source.len() - 1)
    view := outer.slice(1, outer.len() - 1)
    bytes := view.bytes()
    if bytes.get(-1).is_some || bytes.get(bytes.len()).is_some || bytes.get(9223372036854775808).is_some {
        return error("a byte outside the view was visible")
    }
    if bytes.len() != 0 {
        first := bytes.get(0)
        if !first.is_some { return error("missing first byte") }
        if first.value != 0xce { return error("unexpected first byte") }
    }
    return io::print(view.clone() + ":" + view.len().to_str())
}
PLEB
    # The seed rejects this program (E001: option value may be absent).
    reject_check nested-file-view E001

    cat > "$scratch/manifest-view.pleb" <<'PLEB'
import std/io
import std/process
import manifest

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    line := source.slice(4, source.len() - 4).trim()
    key, raw, assignment_error := manifest::assignment(line)
    if assignment_error != noerr { return assignment_error }
    if key != "dep" { return error("wrong key") }
    value, problem := manifest::read_string(raw)
    if problem != noerr { return problem }
    return io::print(value)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-view.pleb" "$scratch/manifest-view" -l "$root/compiler"
    verify_native_image "$scratch/manifest-view"
    # Invalid escape sequences outside the selected assignment are never decoded.
    printf '%s' '"A\q   dep = "λ=repo"   \q"!' > "$scratch/view-input"
    test "$(/usr/bin/env -i "$scratch/manifest-view" "$scratch/view-input")" = 'λ=repo'
    # NBSP and U+3000 also trim at UTF-8 character boundaries.
    printf 'ERR!\302\240dep = \343\200\200"%s"\302\240BAD!' 'λ\"repo' > "$scratch/view-input"
    test "$(/usr/bin/env -i "$scratch/manifest-view" "$scratch/view-input")" = 'λ"repo'
    printf '%s' 'ERR! dep = "" BAD!' > "$scratch/view-input"
    /usr/bin/env -i "$scratch/manifest-view" "$scratch/view-input" > "$scratch/out"
    printf '\n' | cmp - "$scratch/out"

    verify_view_error() {
        printf 'ERR!%sBAD!' "$1" > "$scratch/view-input"
        status=0
        /usr/bin/env -i "$scratch/manifest-view" "$scratch/view-input" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = "$2"
    }
    verify_view_error ' dep ' 'expected a manifest key and value'
    verify_view_error ' dep = ' 'expected a quoted string'
    verify_view_error ' dep = "\q" ' 'unsupported escape in a manifest path or name'
    verify_view_error ' dep = "λ ' 'unterminated quoted string'
    verify_view_error ' dep = "λ"x ' 'unexpected text after quoted string'
    verify_view_error ' wrong = "λ" ' 'wrong key'

    cat > "$scratch/guarded-manifest-view.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    text := if args.len() == 1 { input.slice(4, input.len() - 4).trim() }
        else { if args.len() == 2 { input.slice(0, 4) } else { "" } }
    decoded, decode_error := manifest::read_string(text)
    if decode_error != noerr { return decode_error }
    return io::print(decoded)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-manifest-view.pleb" \
        "$scratch/guarded-manifest-view" -l "$root/compiler"
    verify_native_image "$scratch/guarded-manifest-view"
    guarded="$scratch/guarded-manifest-view"

    # Each decoder call sees only the selected slice, even when the other
    # slice contains an unsupported escape or would fail its bounds check.
    printf '%s' '"\q"  "λ=x"  BAD!' > "$scratch/view-input"
    test "$(/usr/bin/env -i "$guarded" "$scratch/view-input")" = 'λ=x'
    status=0
    /usr/bin/env -i "$guarded" "$scratch/view-input" select-prefix > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'unsupported escape in a manifest path or name\n' | cmp - "$scratch/error"

    printf '%s' '"ab"' > "$scratch/view-input"
    test "$(/usr/bin/env -i "$guarded" "$scratch/view-input" select-prefix)" = ab
    : > "$scratch/view-input"
    status=0
    /usr/bin/env -i "$guarded" "$scratch/view-input" select-empty extra > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'expected a quoted string\n' | cmp - "$scratch/error"

    cat > "$scratch/canonical-parent.pleb" <<'PLEB'
import std/io
import std/process
import project

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    path, problem := io::canonical_file(args[0].clone())
    if problem != noerr { return problem }
    if path.is_some { return io::print(project::directory(path.value)) }
    return io::print("absent")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/canonical-parent.pleb" \
        "$scratch/canonical-parent" -l "$root/compiler"
    verify_native_image "$scratch/canonical-parent"
    mkdir "$scratch/parent λ"
    : > "$scratch/parent λ/input.pleb"
    ln -s "$scratch/parent λ/input.pleb" "$scratch/parent-link"
    test "$(/usr/bin/env -i "$scratch/canonical-parent" "$scratch/parent-link")" = \
        "$(CDPATH="" cd -- "$scratch/parent λ" && pwd -P)"
    test "$(/usr/bin/env -i "$scratch/canonical-parent" "$scratch/missing-parent")" = absent

    cat > "$scratch/canonical-content-read.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, arguments := process::args()
    if arguments != noerr { return arguments }
    path, canonical_error := io::canonical_file(args[0].clone())
    if canonical_error != noerr { return canonical_error }
    if path.is_some {
        contents, read_error := io::read_file(path.value)
        if read_error != noerr { return read_error }
        return io::print(contents)
    }
    return io::print("absent")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/canonical-content-read.pleb" \
        "$scratch/canonical-content-read"
    verify_native_image "$scratch/canonical-content-read"
    printf '%s' 'read λ after canonicalization' > "$scratch/parent λ/input.pleb"
    test "$(/usr/bin/env -i PATH= "$scratch/canonical-content-read" "$scratch/parent-link")" = \
        'read λ after canonicalization'
    test "$(/usr/bin/env -i PATH= "$scratch/canonical-content-read" "$scratch/missing-parent")" = absent
    printf '\377' > "$scratch/parent λ/input.pleb"
    status=0
    /usr/bin/env -i PATH= "$scratch/canonical-content-read" "$scratch/parent-link" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'stream did not contain valid UTF-8'

    cat > "$scratch/nested-manifest-retention.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func decode(source: str) (str, err) {
    bytes := source.bytes()
    rows := manifest::line_spans(&bytes)
    cursor := 0
    saved := ""
    seen := false
    for cursor < rows.len() {
        span := rows[cursor.clone()].clone()
        line := source.slice(span.0, span.1).trim()
        if line != "" {
            value, problem := manifest::read_string(line)
            if problem != noerr { return "", problem }
            if !seen {
                saved = value
                seen = true
            }
        }
        cursor = cursor + 1
    }
    return saved, noerr
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    if args.len() == 1 { return io::print("skip") }
    value, problem := decode(source)
    if problem != noerr { return problem }
    return io::print(value)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/nested-manifest-retention.pleb" \
        "$scratch/nested-manifest-retention" -l "$root/compiler"
    verify_native_image "$scratch/nested-manifest-retention"
    printf "'λ' # preserve first string\n'🪶'\n" > "$scratch/retain-input"
    test "$(/usr/bin/env -i "$scratch/nested-manifest-retention" "$scratch/retain-input")" = skip
    test "$(/usr/bin/env -i "$scratch/nested-manifest-retention" "$scratch/retain-input" read)" = λ
    printf '%s\n' '"first"' '"bad\q"' > "$scratch/retain-input"
    status=0
    /usr/bin/env -i "$scratch/nested-manifest-retention" "$scratch/retain-input" read \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'unsupported escape in a manifest path or name'

    cat > "$scratch/native-manifest-ancestor.pleb" <<'PLEB'
import std/io
import std/process
import project

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    entry, problem := io::canonical_file(args[0].clone())
    if problem != noerr { return problem }
    if entry.is_some {
        parent, path, lookup_error := project::locate_manifest(entry.value)
        if lookup_error != noerr { return lookup_error }
        return io::print(parent + "|" + path)
    }
    return io::print("missing input")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/native-manifest-ancestor.pleb" \
        "$scratch/native-manifest-ancestor" -l "$root/compiler"
    verify_native_image "$scratch/native-manifest-ancestor"
    ancestor=$(CDPATH="" cd -- "$scratch" && pwd -P)/ancestor
    mkdir -p "$ancestor/λ/nested"
    : > "$ancestor/λ/nested/source.pleb"
    : > "$ancestor/pleb.toml"
    test "$(/usr/bin/env -i "$scratch/native-manifest-ancestor" "$ancestor/λ/nested/source.pleb")" = \
        "$ancestor|$ancestor/pleb.toml"
    ln -s ../../pleb.toml "$ancestor/λ/nested/pleb.toml"
    test "$(/usr/bin/env -i "$scratch/native-manifest-ancestor" "$ancestor/λ/nested/source.pleb")" = \
        "$ancestor/λ/nested|$ancestor/pleb.toml"
    rm "$ancestor/λ/nested/pleb.toml"
    ln -s pleb.toml "$ancestor/λ/nested/pleb.toml"
    status=0
    /usr/bin/env -i "$scratch/native-manifest-ancestor" "$ancestor/λ/nested/source.pleb" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = \
        "$ancestor/λ/nested/pleb.toml: Too many levels of symbolic links (os error 40)"

    cat > "$scratch/native-manifest-contents.pleb" <<'PLEB'
import std/io
import std/process
import project

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    entry, entry_error := io::canonical_file(args[0].clone())
    if entry_error != noerr { return entry_error }
    if entry.is_some {
        root, manifest_path, lookup_error := project::locate_manifest(entry.value)
        if lookup_error != noerr { return lookup_error }
        if manifest_path == "" { return io::print("no manifest") }
        contents, read_error := io::read_file(manifest_path)
        if read_error != noerr { return read_error }
        return io::print(root + "|" + contents)
    }
    return io::print("missing input")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/native-manifest-contents.pleb" \
        "$scratch/native-manifest-contents" -l "$root/compiler"
    verify_native_image "$scratch/native-manifest-contents"
    mkdir -p "$scratch/manifest-contents/λ"
    manifest_root=$(CDPATH="" cd -- "$scratch/manifest-contents" && pwd -P)
    : > "$manifest_root/λ/source.pleb"
    printf '%s' 'ancestor manifest λ' > "$manifest_root/pleb.toml"
    test "$(/usr/bin/env -i "$scratch/native-manifest-contents" "$manifest_root/λ/source.pleb")" = \
        "$manifest_root|ancestor manifest λ"
    printf '\377' > "$manifest_root/pleb.toml"
    status=0
    /usr/bin/env -i "$scratch/native-manifest-contents" "$manifest_root/λ/source.pleb" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'stream did not contain valid UTF-8'

    cat > "$scratch/read-counted-path.pleb" <<'PLEB'
import std/io
import std/process

func capture(path: str) str {
    saved := ""
    cursor := 0
    for cursor < path.len() {
        saved = path.clone()
        cursor = cursor + 1
    }
    return saved
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    path_text, path_error := io::read_file(args[0].clone())
    if path_error != noerr { return path_error }
    path := capture(path_text)
    contents, reading := io::read_file(path)
    if reading != noerr { return reading }
    return io::print(contents)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/read-counted-path.pleb" \
        "$scratch/read-counted-path"
    verify_native_image "$scratch/read-counted-path"
    printf '%s' 'valid prefix content' > "$manifest_root/valid λ"
    printf '%s' "$manifest_root/valid λ" > "$scratch/counted-path"
    test "$(/usr/bin/env -i "$scratch/read-counted-path" "$scratch/counted-path")" = \
        'valid prefix content'
    printf '%s\000suffix' "$manifest_root/valid λ" > "$scratch/counted-path"
    status=0
    /usr/bin/env -i "$scratch/read-counted-path" "$scratch/counted-path" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = 'file name contained an unexpected NUL byte'

    cat > "$scratch/stack-driven-loop.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func positions(source: str) list<int> {
    bytes := source.bytes()
    indices: list<int>
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x2b { indices.push(index.clone()) }
    }
    return indices
}

func contains_first(pending: list<int>) bool {
    stack := pending
    found := false
    for stack.len() != 0 {
        top := stack[stack.len() - 1].clone()
        stack.pop()
        if top == 0 {
            stack.push(-1)
            stack.push(-2)
        } else if top == -1 { found = true }
    }
    return found
}

func main() err {
    args, arguments := process::args()
    if arguments != noerr { return arguments }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    indices := positions(source)
    if contains_first(indices) { return io::print("first") }
    return io::print("other")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/stack-driven-loop.pleb" \
        "$scratch/stack-driven-loop" -l "$root/compiler"
    verify_native_image "$scratch/stack-driven-loop"
    : > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/stack-driven-loop" "$scratch/stack-input")" = other
    printf '%s' '+λ+' > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/stack-driven-loop" "$scratch/stack-input")" = first
    printf '%s' 'λ+' > "$scratch/stack-input"
    test "$(/usr/bin/env -i "$scratch/stack-driven-loop" "$scratch/stack-input")" = other

    if [ "$host" = linux ]; then
        cat > "$scratch/formatted-canonical-error.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input := args[0].clone()
    path, failure := io::canonical_file(input.clone())
    if failure != noerr { return error("%s: %s", input, failure) }
    if path.is_some {
        text, read_error := io::read_file(path.value)
        if read_error != noerr { return read_error }
        return io::print(text)
    }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/formatted-canonical-error.pleb" \
            "$scratch/formatted-canonical-error" -l "$root/compiler"
        verify_native_image "$scratch/formatted-canonical-error"
        cat > "$scratch/formatted-read-error.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input := args[0].clone()
    text, read_error := io::read_file(input.clone())
    if read_error != noerr { return error("%s: %s", input, read_error) }
    found := false
    bytes := text.bytes()
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        if lexer::at(&bytes, cursor.clone()) == 0x2b { found = true }
    }
    return io::print(if found { "found" } else { "missing" })
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/formatted-read-error.pleb" \
            "$scratch/formatted-read-error" -l "$root/compiler"
        verify_native_image "$scratch/formatted-read-error"
        printf '%s' '+λ' > "$scratch/formatted-input"
        test "$(/usr/bin/env -i "$scratch/formatted-canonical-error" "$scratch/formatted-input")" = '+λ'
        test "$(/usr/bin/env -i "$scratch/formatted-read-error" "$scratch/formatted-input")" = found
        test "$(/usr/bin/env -i "$scratch/formatted-canonical-error" "$scratch/absent-file")" = missing
        ln -s formatted-link "$scratch/formatted-link"
        for name in formatted-canonical-error formatted-read-error; do
            status=0
            /usr/bin/env -i "$scratch/$name" "$scratch/formatted-link" > "$scratch/out" 2> "$scratch/error" || status=$?
            test "$status" -eq 1
            test ! -s "$scratch/out"
            test "$(cat "$scratch/error")" = "$scratch/formatted-link: Too many levels of symbolic links (os error 40)"
        done

        cat > "$scratch/canonical-compare.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    input := args[0].clone()
    path, problem := io::canonical_file(input.clone())
    if problem != noerr { return error("%s: %s", input, problem) }
    if path.is_some {
        if path.value != "" && path.value == args[1].clone() { return io::print("matched") }
        return io::print("other")
    }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/canonical-compare.pleb" \
            "$scratch/canonical-compare"
        verify_native_image "$scratch/canonical-compare"
        canonical_input=$(realpath "$scratch/formatted-input")
        test "$(/usr/bin/env -i "$scratch/canonical-compare" "$scratch/formatted-input" "$canonical_input")" = matched
        test "$(/usr/bin/env -i "$scratch/canonical-compare" "$scratch/formatted-input" "$scratch/absent-file")" = other
        test "$(/usr/bin/env -i "$scratch/canonical-compare" "$scratch/absent-file")" = missing

        cat > "$scratch/canonical-and-file.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func has_plus(source: str) bool {
    bytes := source.bytes()
    found := false
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        if lexer::at(&bytes, cursor.clone()) == 0x2b && cursor.clone() + 1 == bytes.len() {
            found = true
            break
        }
    }
    return found
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    before_path := args[0].clone()
    after_path := args[1].clone()
    first, before_error := io::canonical_file(before_path.clone())
    if before_error != noerr { return error("%s: %s", before_path, before_error) }
    if first.is_some {
        second, after_error := io::read_file(after_path.clone())
        if after_error != noerr { return error("%s: %s", after_path, after_error) }
        if has_plus(second) {
            return io::print(if has_plus(first.value) { "both" } else { "second" })
        }
        return io::print(if has_plus(first.value) { "first" } else { "neither" })
    }
    return io::print("absent")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/canonical-and-file.pleb" \
            "$scratch/canonical-and-file" -l "$root/compiler"
        verify_native_image "$scratch/canonical-and-file"
        cat > "$scratch/two-checked-files.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func has_plus(source: str) bool {
    bytes := source.bytes()
    found := false
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        if lexer::at(&bytes, cursor.clone()) == 0x2b && cursor.clone() + 1 == bytes.len() {
            found = true
            break
        }
    }
    return found
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    before_path := args[0].clone()
    after_path := args[1].clone()
    first, before_error := io::read_file(before_path.clone())
    if before_error != noerr { return error("%s: %s", before_path, before_error) }
    second, after_error := io::read_file(after_path.clone())
    if after_error != noerr { return error("%s: %s", after_path, after_error) }
    if has_plus(second) {
        return io::print(if has_plus(first) { "both" } else { "second" })
    }
    return io::print(if has_plus(first) { "first" } else { "neither" })
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/two-checked-files.pleb" \
            "$scratch/two-checked-files" -l "$root/compiler"
        verify_native_image "$scratch/two-checked-files"
        printf '%s' '+' > "$scratch/first+"
        : > "$scratch/second-file"
        for name in canonical-and-file two-checked-files; do
            test "$(/usr/bin/env -i "$scratch/$name" "$scratch/first+" "$scratch/second-file")" = first
        done
        : > "$scratch/first-file"
        printf '%s' 'λ+' > "$scratch/second-file"
        for name in canonical-and-file two-checked-files; do
            test "$(/usr/bin/env -i "$scratch/$name" "$scratch/first-file" "$scratch/second-file")" = second
        done
        printf '\377' > "$scratch/invalid-second-file"
        test "$(/usr/bin/env -i "$scratch/canonical-and-file" "$scratch/absent-file" "$scratch/invalid-second-file")" = absent

        cat > "$scratch/owned-integer-stack.pleb" <<'PLEB'
import std/io
import std/process

func consume(input: int) (bool, err) {
    jobs: list<int> = [input]
    found := false
    for jobs.len() != 0 {
        item := jobs.pop()
        if item.is_some {
            value := item.value
            if value < 0 { return false, error("negative") }
            if value == 2 {
                jobs.push(0)
                found = true
            }
        }
    }
    return found, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    result, failure := consume(args.len() - 1)
    if failure != noerr { return failure }
    return io::print(if result { "found" } else { "missing" })
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/owned-integer-stack.pleb" \
            "$scratch/owned-integer-stack"
        verify_native_image "$scratch/owned-integer-stack"
        test "$(/usr/bin/env -i "$scratch/owned-integer-stack" arg)" = missing
        test "$(/usr/bin/env -i "$scratch/owned-integer-stack" one two three)" = found
        status=0
        /usr/bin/env -i "$scratch/owned-integer-stack" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = negative

        cat > "$scratch/owned-record-stack.pleb" <<'PLEB'
import std/io
import std/process

type Task = (str, str, int, int, int)

func collect(remaining: int) list<(str, str, int, int)> {
    tasks: list<Task> = [("entry", "module", 0, 0, remaining)]
    rows: list<(str, str, int, int)>
    for tasks.len() != 0 {
        task := tasks.pop()
        if task.is_some {
            name, label, first, last, depth := task.value
            if depth < 0 { rows.push(("stop", label.clone(), first, last)) }
            else { rows.push((name.clone(), label.clone(), first, last)) }
            if depth != 0 {
                tasks.push((name, label, 1, 1, 0))
            }
        }
    }
    return rows
}

func count(rows: list<(str, str, int, int)>) (int, err) {
    ranges: list<(int, int)>
    for id := 0; id < rows.len(); id = id + 1 {
        row := rows[id].clone()
        if row.0 == "stop" { return 0, error("stopped") }
        ranges.push((id.clone(), id + 1))
    }
    if ranges.len() == 0 { return 0, noerr }
    return ranges[ranges.len() - 1].1, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    value, failure := count(collect(args.len() - 1))
    if failure != noerr { return failure }
    return io::print(value.to_str())
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/owned-record-stack.pleb" \
            "$scratch/owned-record-stack"
        verify_native_image "$scratch/owned-record-stack"
        test "$(/usr/bin/env -i "$scratch/owned-record-stack" arg)" = 1
        test "$(/usr/bin/env -i "$scratch/owned-record-stack" one two)" = 2
        status=0
        /usr/bin/env -i "$scratch/owned-record-stack" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = stopped

        cat > "$scratch/framed-file-read.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func include(source: str, path: str) (str, err) {
    bytes := source.bytes()
    result := ""
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        if lexer::at(&bytes, offset.clone()) == 0x2b {
            content, problem := io::read_file(path.clone())
            if problem != noerr { return "", problem }
            result = content
            break
        }
    }
    return result, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    content, issue := include(input.clone(), args[1].clone())
    if issue != noerr { return issue }
    return io::print(input + "|" + content)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/framed-file-read.pleb" \
            "$scratch/framed-file-read" -l "$root/compiler"
        verify_native_image "$scratch/framed-file-read"
        printf '%s' 'skip' > "$scratch/source-input"
        test "$(/usr/bin/env -i "$scratch/framed-file-read" "$scratch/source-input" "$scratch/absent-input")" = 'skip|'
        printf '%s' 'λ+tail' > "$scratch/source-input"
        printf '%s' 'second λ' > "$scratch/second-input"
        test "$(/usr/bin/env -i "$scratch/framed-file-read" "$scratch/source-input" "$scratch/second-input")" = 'λ+tail|second λ'
        status=0
        /usr/bin/env -i "$scratch/framed-file-read" "$scratch/source-input" "$scratch/absent-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = 'No such file or directory (os error 2)'

        cat > "$scratch/row-ancestor.pleb" <<'PLEB'
import std/io
import std/process
import lexer
import project

func records(source: str) list<(str, str)> {
    bytes := source.bytes()
    rows: list<(str, str)>
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            rows.push(("prefix", source.slice(0, index.clone())))
        }
    }
    return rows
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := records(source.clone())
    if rows.len() == 0 { return io::print("missing") }
    root, found, issue := project::locate_manifest(rows[0].1.clone())
    if issue != noerr { return issue }
    return io::print(root + "|" + found + "|" + source)
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/row-ancestor.pleb" \
            "$scratch/row-ancestor" -l "$root/compiler"
        verify_native_image "$scratch/row-ancestor"
        row_root="$scratch/row λ"
        mkdir -p "$row_root/nested"
        : > "$row_root/pleb.toml"
        row_path="$row_root/nested/entry.pleb"
        printf '%s' "$row_path:/ignored" > "$scratch/row-ancestor-input"
        test "$(/usr/bin/env -i "$scratch/row-ancestor" "$scratch/row-ancestor-input")" = \
            "$row_root|$row_root/pleb.toml|$row_path:/ignored"
        printf '%s\000suffix/file.pleb:/ignored' "$row_root/pleb.toml" > "$scratch/row-ancestor-input"
        status=0
        /usr/bin/env -i "$scratch/row-ancestor" "$scratch/row-ancestor-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf '%s\000suffix/pleb.toml: file name contained an unexpected NUL byte\n' \
            "$row_root/pleb.toml" > "$scratch/want"
        cmp "$scratch/error" "$scratch/want"

        cat > "$scratch/frame-error-span.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func scan(source: str) err {
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        marker := lexer::at(&bytes, index.clone())
        if marker == 0x3f { return error("") }
        if marker == 0x21 {
            return error("rejected %s", source.slice(0, index))
        }
    }
    return noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    result := scan(source)
    first_ok := false
    if result == noerr { first_ok = true }
    if args.len() == 1 {
        if first_ok { return io::print("scan=" + result.to_str()) }
        return io::print("error=" + result.to_str())
    }
    second, later := io::read_file(args[1].clone())
    if later != noerr { return later }
    other := scan(second)
    second_ok := false
    if other == noerr { second_ok = true }
    if first_ok {
        if !second_ok { return io::print("second") }
        return io::print("both clear")
    }
    if second_ok { return io::print("first") }
    return io::print("both failed")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/frame-error-span.pleb" \
            "$scratch/frame-error-span" -l "$root/compiler"
        verify_native_image "$scratch/frame-error-span"
        printf '%s' 'clear' > "$scratch/error-span-input"
        test "$(/usr/bin/env -i "$scratch/frame-error-span" "$scratch/error-span-input")" = 'scan=noerr'
        printf '%s' 'λ!' > "$scratch/error-span-input"
        test "$(/usr/bin/env -i "$scratch/frame-error-span" "$scratch/error-span-input")" = 'error=rejected λ'
        printf '%s' '?' > "$scratch/error-span-input"
        test "$(/usr/bin/env -i "$scratch/frame-error-span" "$scratch/error-span-input")" = 'error='

        printf 'clear' > "$scratch/clear-frame"
        printf '?' > "$scratch/failed-frame"
        span="$scratch/frame-error-span"
        test "$(/usr/bin/env -i "$span" "$scratch/clear-frame" "$scratch/clear-frame")" = 'both clear'
        test "$(/usr/bin/env -i "$span" "$scratch/clear-frame" "$scratch/failed-frame")" = second
        test "$(/usr/bin/env -i "$span" "$scratch/failed-frame" "$scratch/clear-frame")" = first
        test "$(/usr/bin/env -i "$span" "$scratch/failed-frame" "$scratch/failed-frame")" = 'both failed'

        cat > "$scratch/checked-error-comparison.pleb" <<'PLEB'
import std/io
import std/process

func present(message: str) bool {
    issue := error("%s", message)
    return noerr != issue
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() == 0 { return io::print("skipped") }
    if args[0] == "first" {
        issue := error("%s:%s", args[2].clone(), args[-1].clone())
        if issue == noerr { return io::print("clear") }
        return io::print("failed")
    }
    return io::print(present(args[1].clone()).to_str())
}
PLEB
        checked="$scratch/checked-error-comparison"
        /usr/bin/env -i PATH= "$compiler" "$target" "$checked.pleb" "$checked"
        verify_native_image "$checked"
        test "$(/usr/bin/env -i "$checked")" = skipped
        test "$(/usr/bin/env -i "$checked" second '')" = true
        test "$(/usr/bin/env -i "$checked" second 'λ')" = true
        (
            for mode in missing first negative; do
                set -- first
                if [ "$mode" = missing ]; then set -- second; fi
                expected='index or key is out of range'
                if [ "$mode" = negative ]; then
                    set -- first a b
                    expected='index is negative or out of range'
                fi
                status=0
                /usr/bin/env -i "$checked" "$@" > "$scratch/out" 2> "$scratch/error" || status=$?
                test "$status" -eq 1
                test ! -s "$scratch/out"
                test "$(cat "$scratch/error")" = "$expected"
            done
        )

        cat > "$scratch/checked-read-status.pleb" <<'PLEB'
import std/io

func main() err {
    left, first := io::read_file("left.txt")
    right, second := io::read_file("right.txt")
    left_ok := first == noerr
    right_ok := second == noerr
    if left_ok != right_ok || (left_ok && left == right) {
        if io::exists("marker") { return io::print("marked") }
        return io::print("yes")
    }
    return io::print("no")
}
PLEB
        status_program="$scratch/checked-read-status"
        /usr/bin/env -i PATH= "$compiler" "$target" "$status_program.pleb" "$status_program"
        verify_native_image "$status_program"
        mkdir "$scratch/status-inputs"
        (
            cd "$scratch/status-inputs"
            test "$(/usr/bin/env -i "$status_program")" = no
            printf 'λ' > left.txt
            test "$(/usr/bin/env -i "$status_program")" = yes
            printf 'λ' > right.txt
            test "$(/usr/bin/env -i "$status_program")" = yes
            printf 'x' > right.txt
            test "$(/usr/bin/env -i "$status_program")" = no
            mkdir marker
            printf '\377' > left.txt
            test "$(/usr/bin/env -i "$status_program")" = marked
            printf '\377' > right.txt
            test "$(/usr/bin/env -i "$status_program")" = no
        )

        cat > "$scratch/retained-read-output.pleb" <<'PLEB'
import std/io

func main() err {
    first, a := io::read_file("first")
    if a != noerr { return a }
    middle, b := io::read_file("middle")
    if b != noerr { return b }
    last, c := io::read_file("last")
    if c != noerr { return c }
    return io::print("[" + first + "/" + middle + "/" + last + "]")
}
PLEB
        saved_text="$scratch/retained-read-output"
        /usr/bin/env -i PATH= "$compiler" "$target" "$saved_text.pleb" "$saved_text"
        verify_native_image "$saved_text"
        (
            cd "$scratch/status-inputs"
            printf 'a\000b' > first
            : > middle
            printf 'β' > last
            /usr/bin/env -i "$saved_text" > out 2> error
            test ! -s error
            printf '[a\000b//β]\n' | cmp - out
            printf '\377' > middle
            status=0
            /usr/bin/env -i "$saved_text" > out 2> error || status=$?
            test "$status" -eq 1
            test ! -s out
            printf 'stream did not contain valid UTF-8\n' | cmp - error
        )

        cat > "$scratch/checked-argument-literal.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args[0].slice(0, 1) == "x" { return io::print("x") }
    return io::print("other")
}
PLEB
        argument_text="$scratch/checked-argument-literal"
        /usr/bin/env -i PATH= "$compiler" "$target" "$argument_text.pleb" "$argument_text"
        verify_native_image "$argument_text"
        test "$(/usr/bin/env -i "$argument_text" x)" = x
        test "$(/usr/bin/env -i "$argument_text" y)" = other
        status=0
        /usr/bin/env -i "$argument_text" 'λ' > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"

        cat > "$scratch/checked-joined-equality.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    text, read_error := io::read_file("input-text")
    if read_error != noerr { return read_error }
    if (args[0].slice(text.len() - 1, text.len()) + "!") == (text.clone() + "!") {
        return io::print("same:" + text)
    }
    return io::print("other:" + text)
}
PLEB
        joined="$scratch/checked-joined-equality"
        /usr/bin/env -i PATH= "$compiler" "$target" "$joined.pleb" "$joined"
        verify_native_image "$joined"
        (
            cd "$scratch"
            printf x > input-text
            test "$(/usr/bin/env -i "$joined" x)" = 'same:x'
            test "$(/usr/bin/env -i "$joined" y)" = 'other:x'
            for mode in missing negative boundary; do
                : > input-text
                set --
                expected='index or key is out of range'
                if [ "$mode" = negative ]; then
                    set -- x
                    expected='index is negative or out of range'
                elif [ "$mode" = boundary ]; then
                    printf zz > input-text
                    set -- 'λ'
                    expected='string slice is outside UTF-8 boundaries'
                fi
                status=0
                /usr/bin/env -i "$joined" "$@" > out 2> error || status=$?
                test "$status" -eq 1
                test ! -s out
                printf '%s\n' "$expected" | cmp - error
            done
        )

        cat > "$scratch/module-components.pleb" <<'PLEB'
import std/io
import std/process
import std/str
import project

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() != 2 { return error("expected root and module") }
    root := args[0].clone()
    name := args[1].clone()
    parts := name.split("/")
    relative := str::join("/", parts.slice(1, parts.len()))
    found, issue := project::candidates(root, relative)
    if issue != noerr { return issue }
    if found.is_some { return io::print(found.value) }
    return io::print("missing")
}
PLEB
        module="$scratch/module-components"
        /usr/bin/env -i PATH= "$compiler" "$target" "$module.pleb" "$module" -l "$root/compiler"
        verify_native_image "$module"
        package="$scratch/module components λ"
        mkdir -p "$package/nested"
        : > "$package/nested/lib.pleb"
        : > "$package/text.pleb"
        test "$(/usr/bin/env -i "$module" "$package" 'pkg/nested')" = "$package/nested/lib.pleb"
        test "$(/usr/bin/env -i "$module" "$package" '/text')" = "$package/text.pleb"
        test "$(/usr/bin/env -i "$module" "$package" 'pkg/unavailable')" = missing
        test "$(/usr/bin/env -i "$module" "$package/text.pleb" 'pkg')" = "$package/text.pleb"
        test "$(/usr/bin/env -i "$module" "$package/text.pleb" 'pkg/')" = "$package/text.pleb"
        ln -s cycle.pleb "$package/cycle.pleb"
        /usr/bin/env -i "$module" "$package" 'pkg/cycle' > "$scratch/out" 2> "$scratch/error"
        printf 'missing\n' | cmp - "$scratch/out"
        test ! -s "$scratch/error"

        cat > "$scratch/record-error-offset.pleb" <<'PLEB'
import std/io
import std/process
type Row = (str,str,int,int)
func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    if args.len() == 0 { return io::print("skip") }
    empty: list<Row>
    entries: list<Row> = [("a","first",3,8),("b","second",11,17)]
    rows := if args[0] == "take" {entries} else {empty}
    i := args.len() - 2
    marker := error("span %d..%d",rows[i.clone()].002,rows[i].3)
    if noerr == marker {return io::print("clear")}
    return io::print(marker.to_str())
}
PLEB
        offset="$scratch/record-error-offset"
        /usr/bin/env -i PATH= "$compiler" "$target" "$offset.pleb" "$offset"
        verify_native_image "$offset"
        test "$(/usr/bin/env -i "$offset")" = skip
        test "$(/usr/bin/env -i "$offset" take x)" = 'span 3..8'
        test "$(/usr/bin/env -i "$offset" take x y)" = 'span 11..17'
        for mode in take empty; do
            status=0
            if [ "$mode" = take ]; then
                /usr/bin/env -i "$offset" take > "$scratch/out" 2> "$scratch/error" || status=$?
                expected='index is negative or out of range'
            else
                /usr/bin/env -i "$offset" empty x > "$scratch/out" 2> "$scratch/error" || status=$?
                expected='index or key is out of range'
            fi
            test "$status" -eq 1
            test ! -s "$scratch/out"
            test "$(cat "$scratch/error")" = "$expected"
        done

        cat > "$scratch/assignment-order.pleb" <<'PLEB'
import std/io

struct Counter { n: int, }
func next(counter: &mut Counter) int {
    counter.n = counter.n.clone() + 1
    return 7
}
func selected(counter: &Counter) int { return counter.n.clone() }

law additive_identity { for value: int: value + 0 == value }
proof { done }
func main() err {
    state := Counter{n: 0}
    values := [10, 11]
    values[selected(&state)] = next(&mut state)
    return io::print(values[0].to_str() + "," + values[1].to_str())
}
PLEB
        assignment="$scratch/assignment-order"
        /usr/bin/env -i PATH= "$compiler" "$target" "$assignment.pleb" "$assignment"
        verify_native_image "$assignment"
        test "$(/usr/bin/env -i "$assignment")" = "10,7"

        for proof_case in false missing extra; do
            case "$proof_case" in
                false) goal='1 == 2'; proof='proof { done }'; expected=E205 ;;
                missing) goal='1 == 1'; proof='proof {}'; expected=E204 ;;
                extra) goal='true'; proof='proof { done
done }'; expected=E204 ;;
            esac
            source="$scratch/proof-$proof_case.pleb"
            output="$scratch/proof-$proof_case"
            printf 'law verified { %s }\n%s\nfunc main() err { return noerr }\n' "$goal" "$proof" > "$source"
            status=0
            /usr/bin/env -i PATH= "$compiler" "$target" "$source" "$output" > "$scratch/out" 2> "$scratch/error" || status=$?
            test "$status" -eq 1
            test ! -s "$scratch/out"
            test ! -e "$output"
            grep -F "$expected" "$scratch/error" >/dev/null
        done

        cat > "$scratch/integer-map.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func values(source: str) (map<str, int>, map<str, int>) {
    bytes := source.bytes()
    numbers: map<str, int>
    copies: map<str, int>
    for index := 0; index < bytes.len(); index = index + 1 {
        marker := lexer::at(&bytes, index.clone())
        if marker == 0x2b { numbers.put("add", index.clone()) }
        else if marker == 0x2d { numbers.put("add", -1) }
        else if marker == 0x30 { numbers.put("zero", 0) }
        else if marker == 0x7c {
            selected := numbers.get("add")
            if selected.is_some { copies.put("copied", selected.value) }
        }
    }
    return numbers, copies
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    numbers, copies := values(source)
    if args[1] == "copied" {
        found := copies.get("copied")
        if found.is_some { return io::print(found.value.to_str()) }
        return io::print("missing")
    }
    selected := numbers.get(args[1].clone())
    if selected.is_some { return io::print(selected.value.to_str()) }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/integer-map.pleb" \
            "$scratch/integer-map" -l "$root/compiler"
        verify_native_image "$scratch/integer-map"
        : > "$scratch/integer-map-input"
        test "$(/usr/bin/env -i "$scratch/integer-map" "$scratch/integer-map-input" add)" = missing
        printf '%s' '+-|+0' > "$scratch/integer-map-input"
        test "$(/usr/bin/env -i "$scratch/integer-map" "$scratch/integer-map-input" add)" = 3
        test "$(/usr/bin/env -i "$scratch/integer-map" "$scratch/integer-map-input" copied)" = -1
        test "$(/usr/bin/env -i "$scratch/integer-map" "$scratch/integer-map-input" zero)" = 0
        test "$(/usr/bin/env -i "$scratch/integer-map" "$scratch/integer-map-input" cop)" = missing
    fi

    cat > "$scratch/dependency-map.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func entries(source: str) map<str, str> {
    bytes := source.bytes()
    table: map<str, str>
    cursor := 0
    for cursor < bytes.len() {
        value := lexer::at(&bytes, cursor.clone())
        if value == 0x23 || value == 0x2f {
            table.put("dep", source.slice(cursor.clone(), cursor.clone() + 1))
        } else if value == 0x21 {
            table.put("other", "unrelated")
        }
        cursor = cursor + 1
    }
    return table
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    table := entries(source)
    entry := table.get(args[1])
    if entry.is_some { return io::print(entry.value) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/dependency-map.pleb" "$scratch/dependency-map" -l "$root/compiler"
    verify_native_image "$scratch/dependency-map"
    printf '%s' '#/!' > "$scratch/map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/dependency-map" "$scratch/map-input" dep)" = '/'
    test "$(/usr/bin/env -i PATH= "$scratch/dependency-map" "$scratch/map-input" other)" = unrelated
    test "$(/usr/bin/env -i PATH= "$scratch/dependency-map" "$scratch/map-input" de)" = missing
    test "$(/usr/bin/env -i PATH= "$scratch/dependency-map" "$scratch/map-input" dex)" = missing
    : > "$scratch/map-input"
    test "$(/usr/bin/env -i PATH= "$scratch/dependency-map" "$scratch/map-input" dep)" = missing
    if [ "$host" = linux ]; then
        cat > "$scratch/guarded-map.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func collect(source: str) map<str, str> {
    fallback: map<str, str>
    fallback.put("example", "empty")
    if source.len() == 0 { return fallback }
    bytes := source.bytes()
    found: map<str, str>
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        if lexer::at(&bytes, cursor.clone()) == 0x3d {
            found.put("example", source.slice(cursor.clone() + 1, bytes.len()))
            break
        }
    }
    return found
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0])
    if read_error != noerr { return read_error }
    entries := collect(source)
    path := entries.get("example")
    if path.is_some { return io::print("found:" + path.value) }
    return io::print("missing")
}
PLEB
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-map.pleb" \
            "$scratch/guarded-map" -l "$root/compiler"
        verify_native_image "$scratch/guarded-map"
        : > "$scratch/map-input"
        test "$(/usr/bin/env -i "$scratch/guarded-map" "$scratch/map-input")" = found:empty
        printf '%s' 'no key' > "$scratch/map-input"
        test "$(/usr/bin/env -i "$scratch/guarded-map" "$scratch/map-input")" = missing
        printf '%s' 'λ=β=tail' > "$scratch/map-input"
        test "$(/usr/bin/env -i "$scratch/guarded-map" "$scratch/map-input")" = found:β=tail
    fi
    cat > "$scratch/map-view-key.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func entries(source: str) map<str, str> {
    bytes := source.bytes()
    table: map<str, str>
    cursor := 0
    for cursor < bytes.len() {
        value := lexer::at(&bytes, cursor.clone())
        if value == 0x23 || value == 0x2f {
            table.put("dep", source.slice(cursor.clone(), cursor.clone() + 1))
        } else if value == 0x2a {
            table.put("λ", "unicode")
        } else if value == 0x21 {
            table.put("other", "unrelated")
        }
        cursor = cursor + 1
    }
    return table
}

func main() err {
    args, arg_error := process::args()
    if arg_error != noerr { return arg_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    table := entries(source.clone())
    parts := source.trim().split("=")
    if parts.len() < 2 { return io::print("missing delimiter") }
    entry := table.get(parts[0].clone().trim())
    if entry.is_some { return io::print(entry.value) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/map-view-key.pleb" "$scratch/map-view-key" -l "$root/compiler"
    verify_native_image "$scratch/map-view-key"
    printf '%s' ' dep =#/!' > "$scratch/map-input"
    test "$(/usr/bin/env -i "$scratch/map-view-key" "$scratch/map-input")" = '/'
    printf ' \302\240λ\343\200\200 =#*' > "$scratch/map-input"
    test "$(/usr/bin/env -i "$scratch/map-view-key" "$scratch/map-input")" = unicode
    printf 'dep\000 =#' > "$scratch/map-input"
    test "$(/usr/bin/env -i "$scratch/map-view-key" "$scratch/map-input")" = missing
    printf '%s' 'dep#' > "$scratch/map-input"
    test "$(/usr/bin/env -i "$scratch/map-view-key" "$scratch/map-input")" = 'missing delimiter'

    cat > "$scratch/map-stored-text.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func entries(source: str) map<str, str> {
    bytes := source.bytes()
    table: map<str, str>
    saved := ""
    cursor := 0
    for cursor < bytes.len() {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x23 || marker == 0x2f {
            saved = source.slice(cursor.clone(), cursor.clone() + 1)
        } else if marker == 0x21 {
            table.put("entry", saved.clone())
        } else if marker == 0x2a {
            table.put("other", saved.clone())
        }
        cursor = cursor + 1
    }
    return table
}

func main() err {
    args, argument := process::args()
    if argument != noerr { return argument }
    source, reading := io::read_file(args[0].clone())
    if reading != noerr { return reading }
    table := entries(source)
    value := table.get(args[1])
    if value.is_some { return io::print(value.value) }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/map-stored-text.pleb" "$scratch/map-stored-text" -l "$root/compiler"
    verify_native_image "$scratch/map-stored-text"
    printf '%s' '#!/*' > "$scratch/map-input"
    test "$(/usr/bin/env -i "$scratch/map-stored-text" "$scratch/map-input" entry)" = '#'
    test "$(/usr/bin/env -i "$scratch/map-stored-text" "$scratch/map-input" other)" = '/'
    test "$(/usr/bin/env -i "$scratch/map-stored-text" "$scratch/map-input" missing)" = missing
    printf '%s' '!' > "$scratch/map-input"
    /usr/bin/env -i "$scratch/map-stored-text" "$scratch/map-input" entry > "$scratch/out"
    printf '\n' | cmp - "$scratch/out"

fi

if [ "$host" = linux ]; then
    cat > "$scratch/call-site-cursor.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len())))
        }
    }
    return items
}

struct CallSites {
    next: int,
}

func visit(name: str, sites: &mut CallSites) (int, err) {
    if name == "stop" { return 0, error("stopped") }
    current := sites.next.clone()
    sites.next = current.clone() + 1
    return current, noerr
}

func count_sites(input: list<(str, str)>) (int, err) {
    sites: CallSites
    for id := 0; id < input.len(); id = id + 1 {
        row := input[id].clone()
        ignored, problem := visit(row.0, &mut sites)
        if problem != noerr { return 0, problem }
    }
    return sites.next, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    count, count_error := count_sites(rows(source))
    if count_error != noerr { return count_error }
    return io::print(count.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/call-site-cursor.pleb" \
        "$scratch/call-site-cursor" -l "$root/compiler"
    verify_native_image "$scratch/call-site-cursor"
    : > "$scratch/cursor-input"
    test "$(/usr/bin/env -i "$scratch/call-site-cursor" "$scratch/cursor-input")" = 0
    printf 'α:β:\000:' > "$scratch/cursor-input"
    test "$(/usr/bin/env -i "$scratch/call-site-cursor" "$scratch/cursor-input")" = 3
    printf 'stop:' > "$scratch/cursor-input"
    status=0
    /usr/bin/env -i "$scratch/call-site-cursor" "$scratch/cursor-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = stopped
fi

if [ "$host" = linux ]; then
    cat > "$scratch/fixed-split-map-key.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func has_duplicate(source: str, start: int) bool {
    fixed := ["flag/left", "flag/right", "", "α/β", "α/γ", "/tail"]
    seen: map<str, str>
    repeated := false
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if index >= start.clone() && lexer::at(&bytes, index.clone()) == 0x23 {
            text := fixed[index.clone() + start.clone()].clone()
            first := text.split("/")[0].clone()
            if seen.get(first.clone()).is_some { repeated = true }
            seen.put(first, "")
        }
    }
    return repeated
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, failure := io::read_file(args[0].clone())
    if failure != noerr { return failure }
    return io::print(if has_duplicate(source, args.len() - 2) { "repeat" } else { "unique" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/fixed-split-map-key.pleb" \
        "$scratch/fixed-split-map-key" -l "$root/compiler"
    verify_native_image "$scratch/fixed-split-map-key"
    printf '...##' > "$scratch/fixed-key-input"
    test "$(/usr/bin/env -i "$scratch/fixed-split-map-key" "$scratch/fixed-key-input" zero)" = repeat
    printf '.##' > "$scratch/fixed-key-input"
    test "$(/usr/bin/env -i "$scratch/fixed-split-map-key" "$scratch/fixed-key-input" zero)" = unique
    printf '......#' > "$scratch/fixed-key-input"
    status=0
    /usr/bin/env -i "$scratch/fixed-split-map-key" "$scratch/fixed-key-input" zero \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "index or key is out of range"
    printf '#' > "$scratch/fixed-key-input"
    status=0
    /usr/bin/env -i "$scratch/fixed-split-map-key" "$scratch/fixed-key-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "index is negative or out of range"
    printf '......' > "$scratch/fixed-key-input"
    test "$(/usr/bin/env -i "$scratch/fixed-split-map-key" "$scratch/fixed-key-input" zero)" = unique
fi

if [ "$host" = linux ]; then
    cat > "$scratch/module-ranges.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len())))
        }
    }
    return items
}

func count_sites(input: list<(str, str)>) (int, err) {
    ranges: list<(int, int)>
    for id := 0; id < input.len(); id = id + 1 {
        row := input[id].clone()
        if row.0 == "stop" { return 0, error("stopped") }
        ranges.push((id.clone(), id + 1))
    }
    if ranges.len() == 0 { return 0, noerr }
    first, last := ranges[ranges.len() - 1].clone()
    return last, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    count, count_error := count_sites(rows(source))
    if count_error != noerr { return count_error }
    return io::print(count.to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/module-ranges.pleb" \
        "$scratch/module-ranges" -l "$root/compiler"
    verify_native_image "$scratch/module-ranges"
    : > "$scratch/ranges-input"
    test "$(/usr/bin/env -i "$scratch/module-ranges" "$scratch/ranges-input")" = 0
    printf 'α:β:\000:' > "$scratch/ranges-input"
    test "$(/usr/bin/env -i "$scratch/module-ranges" "$scratch/ranges-input")" = 3
    printf 'stop:' > "$scratch/ranges-input"
    status=0
    /usr/bin/env -i "$scratch/module-ranges" "$scratch/ranges-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = stopped
fi

if [ "$host" = linux ]; then
    cat > "$scratch/frame-slice-equality.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func scan(source: str) bool {
    bytes := source.bytes()
    saved := ""
    cut := 0
    found := false
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        marker := lexer::at(&bytes, cursor.clone())
        if marker == 0x23 {
            saved = source.slice(0, cursor.clone())
            cut = cursor.clone()
        } else if marker == 0x3f {
            cut = cursor.clone()
        } else if marker == 0x21 && saved.slice(0, cut.clone()) == "ok" &&
                lexer::at(&bytes, cursor.clone() + 1) == 0x2b {
            found = true
        }
    }
    return found
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(if scan(source) { "found" } else { "missing" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/frame-slice-equality.pleb" \
        "$scratch/frame-slice-equality" -l "$root/compiler"
    verify_native_image "$scratch/frame-slice-equality"
    printf 'ok#!-!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-slice-equality" "$scratch/frame-slice-input")" = found
    printf 'λ#!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-slice-equality" "$scratch/frame-slice-input")" = missing
    printf 'ok#?!+' > "$scratch/frame-slice-input"
    status=0
    /usr/bin/env -i "$scratch/frame-slice-equality" "$scratch/frame-slice-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "string slice is outside UTF-8 boundaries"
    for method in starts_with ends_with; do
        sed "s/saved.slice(0, cut.clone()) == \"ok\"/saved.slice(0, cut.clone()).$method(\"ok\")/" \
            "$scratch/frame-slice-equality.pleb" > "$scratch/frame-$method.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/frame-$method.pleb" \
            "$scratch/frame-$method" -l "$root/compiler"
        verify_native_image "$scratch/frame-$method"
    done
    printf 'okay#!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-starts_with" "$scratch/frame-slice-input")" = found
    test "$(/usr/bin/env -i "$scratch/frame-ends_with" "$scratch/frame-slice-input")" = missing
    printf 'okay-ok#!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-ends_with" "$scratch/frame-slice-input")" = found
    sed 's/saved.slice(0, cut.clone()) == "ok"/(saved.slice(0, cut.clone()) + ".sfx") == "ok.sfx"/' \
        "$scratch/frame-slice-equality.pleb" > "$scratch/frame-concat-equality.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/frame-concat-equality.pleb" \
        "$scratch/frame-concat-equality" -l "$root/compiler"
    verify_native_image "$scratch/frame-concat-equality"
    printf 'ok#!-!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-concat-equality" "$scratch/frame-slice-input")" = found
    printf 'op#!+' > "$scratch/frame-slice-input"
    test "$(/usr/bin/env -i "$scratch/frame-concat-equality" "$scratch/frame-slice-input")" = missing
    for method in starts_with ends_with; do
        literal=ok
        if [ "$method" = ends_with ]; then literal=-ok.sfx; fi
        sed "s/saved.slice(0, cut.clone()) == \"ok\"/(saved.slice(0, cut.clone()) + \".sfx\").$method(\"$literal\")/" \
            "$scratch/frame-slice-equality.pleb" > "$scratch/frame-concat-$method.pleb"
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/frame-concat-$method.pleb" \
            "$scratch/frame-concat-$method" -l "$root/compiler"
        verify_native_image "$scratch/frame-concat-$method"
        printf 'ok-prefix#!-!+' > "$scratch/frame-slice-input"
        prefix=$(/usr/bin/env -i "$scratch/frame-concat-$method" "$scratch/frame-slice-input")
        printf 'tail-ok#!+' > "$scratch/frame-slice-input"
        suffix=$(/usr/bin/env -i "$scratch/frame-concat-$method" "$scratch/frame-slice-input")
        if [ "$method" = starts_with ]; then
            test "$prefix" = found
            test "$suffix" = missing
        else
            test "$prefix" = missing
            test "$suffix" = found
        fi
        printf 'ok#?!+' > "$scratch/frame-slice-input"
        status=0
        /usr/bin/env -i "$scratch/frame-concat-$method" "$scratch/frame-slice-input" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        test "$(cat "$scratch/error")" = "string slice is outside UTF-8 boundaries"
    done
fi

if [ "$host" = linux ]; then
    cat > "$scratch/saved-path.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func check(source: str, enabled: bool) (bool, err) {
    bytes := source.bytes()
    saved := ""
    found := false
    for index := 0; index < bytes.len(); index = index + 1 {
        marker := lexer::at(&bytes, index.clone())
        if marker == 0x23 {
            saved = source.slice(0, index.clone())
        } else if marker == 0x21 && enabled.clone() {
            path, problem := io::canonical_file(saved.clone())
            if problem != noerr { return false, problem }
            if path.is_some { found = true }
        }
    }
    return found, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    found, lookup_error := check(source, args.len() > 1)
    if lookup_error != noerr { return lookup_error }
    return io::print(if found { "found" } else { "missing" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/saved-path.pleb" \
        "$scratch/saved-path" -l "$root/compiler"
    verify_native_image "$scratch/saved-path"
    saved_root=$(CDPATH="" cd -- "$scratch" && pwd -P)
    : > "$saved_root/existing λ"
    ln -s "$saved_root/existing λ" "$saved_root/link λ"
    printf '%s#!' "$saved_root/link λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/saved-path" "$scratch/saved-path-input" enabled)" = found
    printf '%s\000suffix#!' "$saved_root/existing λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/saved-path" "$scratch/saved-path-input")" = missing
    status=0
    /usr/bin/env -i "$scratch/saved-path" "$scratch/saved-path-input" enabled \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "file name contained an unexpected NUL byte"
    sed -e 's/saved := ""/saved := ""\n    cut := 0/' \
        -e 's/saved = source.slice(0, index.clone())/saved = source.slice(0, index.clone())\n            cut = index.clone()\n        } else if marker == 0x3f {\n            cut = index.clone()/' \
        -e 's/io::canonical_file(saved.clone())/io::canonical_file(saved.slice(0, cut.clone()) + ".sfx")/' \
        "$scratch/saved-path.pleb" > "$scratch/saved-slice-path.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/saved-slice-path.pleb" \
        "$scratch/saved-slice-path" -l "$root/compiler"
    verify_native_image "$scratch/saved-slice-path"
    : > "$saved_root/existing λ.sfx"
    printf '%s#!' "$saved_root/existing λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/saved-slice-path" "$scratch/saved-path-input" enabled)" = found
    printf '%s#?!' "$saved_root/existing λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/saved-slice-path" "$scratch/saved-path-input")" = missing
    status=0
    /usr/bin/env -i "$scratch/saved-slice-path" "$scratch/saved-path-input" enabled \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "string slice is outside UTF-8 boundaries"
fi

if [ "$host" = linux ]; then
    cross_read="$scratch/cross-read-canonical-slice"
    cat > "$cross_read.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    target, path_error := io::canonical_file(args[0].clone())
    if path_error != noerr { return path_error }
    if target.is_some {
        canonical := target.value
        input, read_error := io::read_file(canonical.clone())
        if read_error != noerr { return read_error }
        found := false
        for offset := 0; offset < input.len(); offset = offset + 1 {
            if args.len() == 1 && canonical.slice(0, offset.clone()) == "/" { found = true }
        }
        return io::print(if found { "absolute" } else { "absent" })
    }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$cross_read.pleb" "$cross_read"
    verify_native_image "$cross_read"
    cross_input="$scratch/λ-cross-read-input"
    test "$(/usr/bin/env -i PATH= "$cross_read" "$cross_input")" = missing
    printf 'xy' > "$cross_input"
    test "$(/usr/bin/env -i PATH= "$cross_read" "$cross_input")" = absolute
    test "$(/usr/bin/env -i PATH= "$cross_read" "$cross_input" skip)" = absent
    dd if=/dev/zero bs=1024 count=1 2>/dev/null | tr '\000' x > "$cross_input"
    status=0
    /usr/bin/env -i PATH= "$cross_read" "$cross_input" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"
    test "$(/usr/bin/env -i PATH= "$cross_read" "$cross_input" skip)" = absent

    computed_bound="$scratch/saved-path-computed-bound"
    cat > "$computed_bound.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    target, path_error := io::canonical_file(args[0].clone())
    if path_error != noerr { return path_error }
    if target.is_some {
        canonical := target.value
        input, read_error := io::read_file(canonical.clone())
        if read_error != noerr { return read_error }
        found := false
        for offset := 0; offset < input.len(); offset = offset + 1 {
            if args.len() == 1 {
                candidate, candidate_error := io::canonical_file(canonical.slice(0, input.len()) + "missing")
                if candidate_error != noerr { return candidate_error }
                if candidate.is_some { found = true }
            }
        }
        return io::print(if found { "absolute" } else { "absent" })
    }
    return io::print("missing")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$computed_bound.pleb" "$computed_bound"
    verify_native_image "$computed_bound"
    probe_dir="$(cd "$scratch" && pwd -P)/computed-bound-path"
    mkdir "$probe_dir"
    printf '%s' 'dependency' > "$probe_dir/missing"
    probe_bytes=$(printf '%s/' "$probe_dir" | wc -c)
    head -c "$probe_bytes" /dev/zero | tr '\000' x > "$probe_dir/input"
    test "$(/usr/bin/env -i PATH= "$computed_bound" "$probe_dir/input")" = absolute
    test "$(/usr/bin/env -i PATH= "$computed_bound" "$probe_dir/input" skip)" = absent
    head -c "$((probe_bytes - 1))" /dev/zero | tr '\000' x > "$probe_dir/input"
    test "$(/usr/bin/env -i PATH= "$computed_bound" "$probe_dir/input")" = absent

    deferred_span="$scratch/deferred-path-span"
    cat > "$deferred_span.pleb" <<'PLEB'
import std/io
import std/process

func lookup(args: &list<str>, source: str) (str, err) {
    found := "absent"
    for offset := 0; offset < source.len(); offset = offset + 1 {
        names := if args.len() == 1 { ["a", "leaf"] } else { ["a"] }
        path := if source.slice(0, offset + 1) + names[1].clone() == "xleaf" { args[0].clone() } else { "/does-not-exist-pleb" }
        result, problem := io::canonical_file(path)
        if problem != noerr { return "", problem }
        if result.is_some { found = "found" }
    }
    return found, noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    result, problem := lookup(&args, source)
    if problem != noerr { return problem }
    return io::print(result)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$deferred_span.pleb" "$deferred_span"
    verify_native_image "$deferred_span"
    : > "$scratch/deferred-span-input"
    test "$(/usr/bin/env -i PATH= "$deferred_span" "$scratch/deferred-span-input" poison)" = absent
    printf 'x' > "$scratch/deferred-span-input"
    test "$(/usr/bin/env -i PATH= "$deferred_span" "$scratch/deferred-span-input")" = found
    status=0
    /usr/bin/env -i PATH= "$deferred_span" "$scratch/deferred-span-input" poison \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
    printf 'λ' > "$scratch/deferred-span-input"
    status=0
    /usr/bin/env -i PATH= "$deferred_span" "$scratch/deferred-span-input" poison \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"

    negative_span="$scratch/negative-path-span"
    sed 's/names\[1\]/names[-1]/' "$deferred_span.pleb" > "$negative_span.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$negative_span.pleb" "$negative_span"
    verify_native_image "$negative_span"
    printf 'x' > "$scratch/deferred-span-input"
    status=0
    /usr/bin/env -i PATH= "$negative_span" "$scratch/deferred-span-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index is negative or out of range\n' | cmp - "$scratch/error"

    ordered_path="$scratch/ordered-path-span"
    cat > "$ordered_path.pleb" <<'PLEB'
import std/io
import std/process

func lookup(args: &list<str>, source: str) (str, err) {
    found := "skipped"
    for offset := 0; offset < source.len(); offset = offset + 1 {
        names := if args.len() == 1 { ["unused", "xy"] } else { ["unused"] }
        target := source.slice(0, offset + 1) + names[1].clone()
        contents, problem := io::read_file(target)
        if problem != noerr { return "", problem }
        found = contents
        break
    }
    return found, noerr
}

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    result, problem := lookup(&args, source)
    if problem != noerr { return problem }
    return io::print(result)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$ordered_path.pleb" "$ordered_path"
    verify_native_image "$ordered_path"
    (
        mkdir "$scratch/ordered-path-input"
        cd "$scratch/ordered-path-input"
        printf 'checked dependency' > xxy
        : > source
        test "$(/usr/bin/env -i PATH= "$ordered_path" source poison)" = skipped
        printf 'x' > source
        test "$(/usr/bin/env -i PATH= "$ordered_path" source)" = 'checked dependency'
        status=0
        /usr/bin/env -i PATH= "$ordered_path" source poison > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"

        printf 'λ' > source
        status=0
        /usr/bin/env -i PATH= "$ordered_path" source poison > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"
    )

    direct_probe="$scratch/lazy-direct-path-probe"
    cat > "$direct_probe.pleb" <<'PLEB'
import std/io
import std/process

func tail(args: &list<str>) list<str> {
    paths: list<str>
    for index := 1; index < args.len(); index = index + 1 {
        paths.push(args[index.clone() + 10].clone())
    }
    return paths
}

func locate(source: str, args: &list<str>) (str, err) {
    result := ""
    for index := 0; index < source.len(); index = index + 1 {
        names := if args.len() == 3 { ["fixed"] } else { tail(args) }
        target := ("./library/" + names[0].clone()) + ".pleb"
        found, lookup_error := io::canonical_file(target)
        if lookup_error != noerr { return "", lookup_error }
        if found.is_some { result = found.value }
        break
    }
    return result, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    resolved, lookup_error := locate(source.clone(), &args)
    if lookup_error != noerr { return lookup_error }
    return io::print(resolved + "|" + source)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$direct_probe.pleb" "$direct_probe"
    verify_native_image "$direct_probe"
    (
        mkdir -p "$scratch/lazy-direct-input/library"
        cd "$scratch/lazy-direct-input"
        : > library/fixed.pleb
        : > source
        test "$(/usr/bin/env -i PATH= "$direct_probe" source checked)" = '|'
        printf 'x' > source
        test "$(/usr/bin/env -i PATH= "$direct_probe" source skip fixed)" = "$(pwd -P)/library/fixed.pleb|x"
        for argument in checked empty; do
            status=0
            if [ "$argument" = checked ]; then
                /usr/bin/env -i PATH= "$direct_probe" source checked \
                    > "$scratch/out" 2> "$scratch/error" || status=$?
            else
                /usr/bin/env -i PATH= "$direct_probe" source \
                    > "$scratch/out" 2> "$scratch/error" || status=$?
            fi
            test "$status" -eq 1
            test ! -s "$scratch/out"
            printf 'index or key is out of range\n' | cmp - "$scratch/error"
        done
    )

    ready_list="$scratch/ready-conditional-path-list"
    sed -e 's/{ \["fixed"\] } else { tail(args) }/{ ["unused", "fixed"] } else { args.clone() }/' \
        -e 's/names\[0\]/names[1]/' "$direct_probe.pleb" > "$ready_list.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$ready_list.pleb" "$ready_list"
    verify_native_image "$ready_list"
    negative_list="$scratch/negative-conditional-path-list"
    sed 's/names\[1\]/names[-1]/' "$ready_list.pleb" > "$negative_list.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$negative_list.pleb" "$negative_list"
    verify_native_image "$negative_list"
    (
        cd "$scratch/lazy-direct-input"
        : > library/other.pleb
        printf 'x' > source
        test "$(/usr/bin/env -i PATH= "$ready_list" source other)" = "$(pwd -P)/library/other.pleb|x"
        test "$(/usr/bin/env -i PATH= "$ready_list" source skipped fixed)" = "$(pwd -P)/library/fixed.pleb|x"
        status=0
        /usr/bin/env -i PATH= "$negative_list" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
    )

    computed_path="$scratch/computed-argument-path"
    sed -e '/        names :=/d' -e 's/names\[1\]/args[source.len() - 2]/' \
        "$ready_list.pleb" > "$computed_path.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$computed_path.pleb" "$computed_path"
    verify_native_image "$computed_path"
    guarded_path="$scratch/concatenated-guard-path"
    sed '/        target :=/c\        target := if ("./" + names[1].clone()).starts_with("./fixed") {\
            "./library/fixed.pleb"\
        } else { "./library/absent.pleb" }' "$ready_list.pleb" > "$guarded_path.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$guarded_path.pleb" "$guarded_path"
    verify_native_image "$guarded_path"
    (
        cd "$scratch/lazy-direct-input"
        printf 'abc' > source
        test "$(/usr/bin/env -i PATH= "$computed_path" source other)" = "$(pwd -P)/library/other.pleb|abc"
        status=0
        /usr/bin/env -i PATH= "$computed_path" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"

        printf 'x' > source
        status=0
        /usr/bin/env -i PATH= "$computed_path" source other > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
        test "$(/usr/bin/env -i PATH= "$guarded_path" source fixed)" = "$(pwd -P)/library/fixed.pleb|x"
        test "$(/usr/bin/env -i PATH= "$guarded_path" source other)" = '|x'
        status=0
        /usr/bin/env -i PATH= "$guarded_path" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
    )

    ordered_guard="$scratch/checked-guard-prefix"
    sed -e 's|"\./" + names\[1\]|source.slice(0, index + 1) + names[1]|' \
        -e 's|starts_with("\./fixed")|starts_with(".fixed")|' "$guarded_path.pleb" > "$ordered_guard.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$ordered_guard.pleb" "$ordered_guard"
    verify_native_image "$ordered_guard"
    (
        cd "$scratch/lazy-direct-input"
        printf '.x' > source
        test "$(/usr/bin/env -i PATH= "$ordered_guard" source fixed)" = "$(pwd -P)/library/fixed.pleb|.x"
        printf 'λ' > source
        status=0
        /usr/bin/env -i PATH= "$ordered_guard" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"
    )

    ready_prefix="$scratch/ready-path-prefix"
    sed -e '/    for index := 0; index < source.len();/i\    prefix := "unused"' \
        -e '/        names :=/i\        if index == 0 {\
            prefix = source.slice(0, 1) + "library/"\
            continue\
        }' \
        -e 's|"\./library/" + names\[0\]|prefix.clone() + names[0]|' \
        "$direct_probe.pleb" > "$ready_prefix.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$ready_prefix.pleb" "$ready_prefix"
    verify_native_image "$ready_prefix"
    (
        mkdir -p "$scratch/ready-path-input/.library"
        cd "$scratch/ready-path-input"
        : > .library/fixed.pleb
        printf '.' > source
        test "$(/usr/bin/env -i PATH= "$ready_prefix" source poison)" = '|.'
        printf '.x' > source
        test "$(/usr/bin/env -i PATH= "$ready_prefix" source skip fixed)" = "$(pwd -P)/.library/fixed.pleb|.x"
        status=0
        /usr/bin/env -i PATH= "$ready_prefix" source poison > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"

        printf 'λ' > source
        status=0
        /usr/bin/env -i PATH= "$ready_prefix" source poison > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"
    )

    affix_probe="$scratch/lazy-text-affix-probe"
    cat > "$affix_probe.pleb" <<'PLEB'
import std/io
import std/process

func tail(args: &list<str>) list<str> {
    paths: list<str>
    for index := 1; index < args.len(); index = index + 1 {
        paths.push(args[index.clone()].clone())
    }
    return paths
}

func locate(source: str, args: &list<str>) (str, err) {
    result := ""
    for index := 0; index < source.len(); index = index + 1 {
        names := if args.len() == 3 { ["keep"] } else { tail(args) }
        target := if names[0].starts_with("keep") || args.len() == 3 { "./library/fixed" }
                else { "./library/ready" }
        found, lookup_error := io::canonical_file(target)
        if lookup_error != noerr { return "", lookup_error }
        if found.is_some { result = found.value }
        break
    }
    return result, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    resolved, lookup_error := locate(source.clone(), &args)
    if lookup_error != noerr { return lookup_error }
    return io::print(resolved + "|" + source)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$affix_probe.pleb" "$affix_probe"
    verify_native_image "$affix_probe"
    computed_affix="$scratch/computed-text-affix-index"
    sed -e 's/if args.len() == 3 { \["keep"\] } else { tail(args) }/tail(args)/' \
        -e 's/names\[0\]/names[source.len() - 2]/' "$affix_probe.pleb" > "$computed_affix.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$computed_affix.pleb" "$computed_affix"
    verify_native_image "$computed_affix"
    conditional_index="$scratch/conditional-text-affix-index"
    sed -e '/        names :=/i\        empty: list<str>' \
        -e 's/{ \["keep"\] }/{ empty.clone() }/' \
        -e 's/names\[0\]/names[source.len() - 2]/' "$affix_probe.pleb" > "$conditional_index.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$conditional_index.pleb" "$conditional_index"
    verify_native_image "$conditional_index"
    (
        mkdir -p "$scratch/lazy-text-affix-input/library"
        cd "$scratch/lazy-text-affix-input"
        : > library/fixed
        : > library/ready
        : > source
        test "$(/usr/bin/env -i PATH= "$affix_probe" source)" = '|'
        printf 'x' > source
        test "$(/usr/bin/env -i PATH= "$affix_probe" source keep)" = "$(pwd -P)/library/fixed|x"
        test "$(/usr/bin/env -i PATH= "$affix_probe" source ready)" = "$(pwd -P)/library/ready|x"
        test "$(/usr/bin/env -i PATH= "$affix_probe" source skip fixed)" = "$(pwd -P)/library/fixed|x"

        status=0
        /usr/bin/env -i PATH= "$computed_affix" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
        printf 'abc' > source
        status=0
        /usr/bin/env -i PATH= "$computed_affix" source > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
        printf 'xy' > source
        test "$(/usr/bin/env -i PATH= "$conditional_index" source keep)" = "$(pwd -P)/library/fixed|xy"
        status=0
        /usr/bin/env -i PATH= "$conditional_index" source marker list > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
        printf 'x' > source
        status=0
        /usr/bin/env -i PATH= "$conditional_index" source marker list > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
    )

    cat > "$scratch/lazy-canonical-guard.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func usable(input: str) bool {
    path, problem := io::canonical_file(input)
    if problem != noerr { return false }
    return path.is_some
}

func check(source: str, enabled: bool) (bool, err) {
    bytes := source.bytes()
    saved := ""
    found := false
    for index := 0; index < bytes.len(); index = index + 1 {
        marker := lexer::at(&bytes, index.clone())
        if marker == 0x23 {
            saved = source.slice(0, index.clone())
        } else if marker == 0x21 {
            if enabled.clone() && usable(saved.clone()) { found = true }
        }
    }
    return found, noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    found, lookup_error := check(source, args.len() > 1)
    if lookup_error != noerr { return lookup_error }
    return io::print(if found { "found" } else { "missing" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/lazy-canonical-guard.pleb" \
        "$scratch/lazy-canonical-guard" -l "$root/compiler"
    verify_native_image "$scratch/lazy-canonical-guard"
    printf '%s#!' "$saved_root/link λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/lazy-canonical-guard" "$scratch/saved-path-input")" = missing
    test "$(/usr/bin/env -i "$scratch/lazy-canonical-guard" "$scratch/saved-path-input" enabled)" = found
    printf '%s\000suffix#!' "$saved_root/existing λ" > "$scratch/saved-path-input"
    test "$(/usr/bin/env -i "$scratch/lazy-canonical-guard" "$scratch/saved-path-input" enabled)" = missing
fi

if [ "$host" = linux ]; then
    cat > "$scratch/manifest-name.pleb" <<'PLEB'
import manifest
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(if manifest::valid_name(source) { "valid" } else { "invalid" })
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/manifest-name.pleb" \
        "$scratch/manifest-name" -l "$root/compiler"
    verify_native_image "$scratch/manifest-name"
    printf 'a_9' > "$scratch/manifest-name-input"
    test "$(/usr/bin/env -i "$scratch/manifest-name" "$scratch/manifest-name-input")" = valid
    printf 'aλ' > "$scratch/manifest-name-input"
    test "$(/usr/bin/env -i "$scratch/manifest-name" "$scratch/manifest-name-input")" = invalid
    printf 'a\000' > "$scratch/manifest-name-input"
    test "$(/usr/bin/env -i "$scratch/manifest-name" "$scratch/manifest-name-input")" = invalid
    : > "$scratch/manifest-name-input"
    test "$(/usr/bin/env -i "$scratch/manifest-name" "$scratch/manifest-name-input")" = invalid
fi

if [ "$host" = linux ]; then
    cat > "$scratch/tokenize-saved.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func take_source(source: str) str {
    bytes := source.bytes()
    saved := ""
    for i := 0; i < bytes.len(); i = i + 1 {
        if lexer::at(&bytes, i.clone()) == 0x7c {
            saved = source.slice(0, i.clone())
            break
        }
    }
    return saved
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    tokens, lex_error := lexer::lex(take_source(source))
    if lex_error != noerr { return lex_error }
    return io::print(tokens.len().to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/tokenize-saved.pleb" \
        "$scratch/tokenize-saved" -l "$root/compiler"
    verify_native_image "$scratch/tokenize-saved"
    printf 'x|\000outside' > "$scratch/tokenize-saved-input"
    test "$(/usr/bin/env -i "$scratch/tokenize-saved" "$scratch/tokenize-saved-input")" = 2
    printf '"unterminated|' > "$scratch/tokenize-saved-input"
    status=0
    /usr/bin/env -i "$scratch/tokenize-saved" "$scratch/tokenize-saved-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    test "$(cat "$scratch/error")" = "E301 0..13 string literal lacks closing quote ⇒ close the string with a double quote"

    cat > "$scratch/tokenize-projected.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func stored_rows(source: str) list<(str, str, int, int)> {
    bytes := source.bytes()
    rows: list<(str, str, int, int)>
    for cursor := 0; cursor < bytes.len(); cursor = cursor + 1 {
        if lexer::at(&bytes, cursor.clone()) == 0x7c {
            rows.push(("saved", source.slice(0, cursor.clone()), 0, cursor.clone()))
            break
        }
    }
    return rows
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    saved := stored_rows(source)
    # Make the producer run before selecting the descriptor to scan.
    printed := io::print(saved.len().to_str())
    if printed != noerr { return printed }
    rows := if args.len() > 1 { saved } else { [("literal", "let word", 0, 8)] }
    tokens, lex_error := lexer::lex(rows[0].1)
    if lex_error != noerr { return lex_error }
    return io::print(tokens.len().to_str())
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/tokenize-projected.pleb" \
        "$scratch/tokenize-projected" -l "$root/compiler"
    verify_native_image "$scratch/tokenize-projected"

    check_projected_lexer() {
        expected_status=$1
        printf '%b' "$2" > "$scratch/expected-out"
        printf '%b' "$3" > "$scratch/expected-error"
        shift 3
        status=0
        /usr/bin/env -i "$scratch/tokenize-projected" "$scratch/tokenize-projected-input" "$@" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq "$expected_status"
        cmp "$scratch/expected-out" "$scratch/out"
        cmp "$scratch/expected-error" "$scratch/error"
    }

    printf 'x|\000outside' > "$scratch/tokenize-projected-input"
    check_projected_lexer 0 '1\n3\n' ''
    check_projected_lexer 0 '1\n2\n' '' stored
    printf '|' > "$scratch/tokenize-projected-input"
    check_projected_lexer 0 '1\n3\n' ''
    check_projected_lexer 0 '1\n1\n' '' stored
    printf 'no boundary' > "$scratch/tokenize-projected-input"
    check_projected_lexer 0 '0\n3\n' ''
    check_projected_lexer 1 '0\n' 'index or key is out of range\n' stored
    printf '"unterminated|' > "$scratch/tokenize-projected-input"
    check_projected_lexer 0 '1\n3\n' ''
    check_projected_lexer 1 '1\n' 'E301 0..13 string literal lacks closing quote ⇒ close the string with a double quote\n' stored
    printf '\377' > "$scratch/tokenize-projected-input"
    check_projected_lexer 1 '' 'stream did not contain valid UTF-8\n'
    check_projected_lexer 1 '' 'stream did not contain valid UTF-8\n' stored
    printf 'a:4.5|' > "$scratch/tokenize-projected-input"
    check_projected_lexer 0 '1\n3\n' ''
    check_projected_lexer 0 '1\n4\n' '' stored
fi

# A later front-end error takes precedence over an earlier lowering error.
mkdir "$scratch/pipeline"
cat > "$scratch/pipeline/dependency.pleb" <<'PLEB'
func invalid() int { return "not an integer" }
PLEB
printf '%s\n' 'import dependency' 'func main() err { return noerr' > "$scratch/pipeline/main.pleb"
status=0
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/pipeline/main.pleb" "$scratch/pipeline/output" \
    > "$scratch/out" 2> "$scratch/error" || status=$?
test "$status" -eq 1
test ! -e "$scratch/pipeline/output"
test ! -s "$scratch/out"
grep -Eq "pipeline/main.pleb:[0-9]+:[0-9]+: error E302: " "$scratch/error"

if [ "$host" = linux ]; then
    cat > "$scratch/native-record-text-edge.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len())))
        }
    }
    return items
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    inputs := rows(source)
    if inputs.len() == 0 { return io::print("empty") }
    row := inputs[0]
    if row.0 == row.1 { return io::print("equal") }
    if row.0.starts_with("std/") && row.1.ends_with("λ") { return io::print("both") }
    if row.0.starts_with("std/") { return io::print("prefix") }
    if row.1.ends_with("λ") { return io::print("suffix") }
    return io::print("neither")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/native-record-text-edge.pleb" \
        "$scratch/native-record-text-edge" -l "$root/compiler"
    input="$scratch/record-text-edge-input"
    printf 'std/pkg:ends-λ' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "both"
    printf 'std/pkg:\000λ\000' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "prefix"
    printf 'xstd/pkg:\000λ' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "suffix"
    printf 'stdpkg:λx' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "neither"
    printf 'λ\000pkg:λ\000pkg' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "equal"
    printf 'λ\000pkg:λ\000end' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "neither"
    printf ':' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "equal"
    : > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-text-edge" "$input")" = "empty"
fi

if [ "$host" = linux ]; then
    cat > "$scratch/native-record-child.pleb" <<'PLEB'
import std/io
import std/process
import lexer

type Plan = (str, str, int, int, list<int>)

func declarations(source: str) list<(str, str)> {
    declarations: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            declarations.push((source.slice(0, index.clone()), "integer"))
        }
    }
    return declarations
}

func make_plans(source: list<(str, str)>) list<Plan> {
    plans: list<Plan>
    for index := 0; index < source.len(); index = index + 1 {
        row := source[index.clone()].clone()
        if row.0 != "skip" {
            value := plans.len()
            plans.push(("integer", "", index.clone(), 0, []))
            plans.push(("operation", "+", 0, 0, [value]))
        }
    }
    return plans
}

func main() err {
    args, argument_error := process::args()
    if argument_error != noerr { return argument_error }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    rows := declarations(source.clone())
    plans := make_plans(rows)
    if args.len() == 1 { return io::print("skipped") }
    row_index := args.len() - 3
    child_index := source.len() - 2
    row := plans[row_index].clone()
    if args[1] == "optional" {
        found := row.4.get(child_index)
        if found.is_some { return io::print(found.value.to_str()) }
        return io::print("missing")
    }
    return io::print(row.4[child_index].to_str())
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/native-record-child.pleb" \
        "$scratch/native-record-child" -l "$root/compiler"
    input="$scratch/record-child-input"
    printf ':x' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-child" "$input")" = skipped
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-child" "$input" one two three)" = 0
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-child" "$input" optional two three)" = 0
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-child" "$input" optional two)" = missing
    printf ':' > "$input"
    test "$(/usr/bin/env -i PATH= "$scratch/native-record-child" "$input" optional two three)" = missing
    printf ':x' > "$input"
    status=0
    /usr/bin/env -i PATH= "$scratch/native-record-child" "$input" one \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index is negative or out of range\n' | cmp - "$scratch/error"
    status=0
    /usr/bin/env -i PATH= "$scratch/native-record-child" "$input" one two \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
    printf ':xy' > "$input"
    status=0
    /usr/bin/env -i PATH= "$scratch/native-record-child" "$input" one two three \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
fi

mkdir "$scratch/linked-mutable"
cat > "$scratch/linked-mutable/left.pleb" <<'PLEB'
func append(values: &mut list<int>, value: int) {
    values.push(value)
}

func count(values: &mut list<int>) int {
    return values.len()
}

func read(value: int) int { return value + 1 }
PLEB
cat > "$scratch/linked-mutable/right.pleb" <<'PLEB'
import left

func read(value: int) int { return left::read(value) * 3 }
PLEB
cat > "$scratch/linked-mutable/main.pleb" <<'PLEB'
import std/io
import left
import right

func main() err {
    values := [2]
    left::append(&mut values, right::read(3))
    count := left::count(&mut values)
    return io::print(count.to_str() + ":" + values[1].to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/linked-mutable/main.pleb" \
    "$scratch/linked-mutable/output"
test "$(/usr/bin/env -i PATH= "$scratch/linked-mutable/output")" = "2:12"

if [ "$host" = linux ]; then
    cat > "$scratch/selected-affix.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, args_error := process::args()
    if args_error != noerr { return args_error }
    index := if args.len() == 2 { 0 } else { 5 }
    words := ["prefix"]
    if args.len() > 0 && words[index].starts_with("pre") &&
            "prefix".ends_with(words[index]) {
        return io::print("matched")
    }
    return io::print("skipped")
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/selected-affix.pleb" "$scratch/selected-affix"
    verify_native_image "$scratch/selected-affix"
    test "$(/usr/bin/env -i PATH= "$scratch/selected-affix")" = skipped
    test "$(/usr/bin/env -i PATH= "$scratch/selected-affix" select valid)" = matched
    status=0
    /usr/bin/env -i PATH= "$scratch/selected-affix" select > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
fi

if [ "$host" = linux ]; then
    cat > "$scratch/restored-two-files.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len())))
        }
    }
    return items
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    stored := rows(source)
    later, later_problem := io::read_file(args[1].clone())
    if later_problem != noerr { return later_problem }
    present := false
    prefix := false
    suffix := false
    for index := 0; index < later.len(); index = index + 1 {
        if args.len() != 2 { break }
        if index >= stored.len() { break }
        row := stored[index].clone()
        present = true
        prefix = row.0.starts_with("std/")
        suffix = row.1.ends_with("λ")
        break
    }
    if present {
        if prefix && suffix { return io::print("both|" + later) }
        if prefix { return io::print("prefix|" + later) }
        if suffix { return io::print("suffix|" + later) }
        return io::print("neither|" + later)
    }
    return io::print("empty|" + later)
}
PLEB
    cat > "$scratch/map-repeated.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len())))
        }
    }
    return items
}

func make_table(input: list<(str, str)>) map<str, str> {
    result: map<str, str>
    for index := 0; index < input.len(); index = index + 1 {
        row := input[index].clone()
        if row.0.starts_with("std/") {
            result.put("match", row.1)
        }
    }
    return result
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    previous := make_table(rows(source))
    later, later_problem := io::read_file(args[1].clone())
    if later_problem != noerr { return later_problem }
    enabled := args.len() == 2
    present := false
    for index := 0; index < later.len(); index = index + 1 {
        if enabled && previous.get("match").is_some { present = true }
    }
    if present { return io::print("matched:" + later) }
    return io::print("missing:" + later)
}
PLEB

    for fixture in restored-two-files map-repeated; do
        /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/$fixture.pleb" "$scratch/$fixture" \
            -l "$root/compiler"
        verify_native_image "$scratch/$fixture"
    done
    first_file="$scratch/first-file"
    later_file="$scratch/later-file"
    printf 'std/first:extra:λ' > "$first_file"
    printf 'second λ' > "$later_file"
    test "$(/usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" "$later_file")" = 'both|second λ'
    test "$(/usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" "$later_file" skip)" = 'empty|second λ'
    test "$(/usr/bin/env -i PATH= "$scratch/map-repeated" "$first_file" "$later_file")" = 'matched:second λ'
    test "$(/usr/bin/env -i PATH= "$scratch/map-repeated" "$first_file" "$later_file" skip)" = 'missing:second λ'
    printf 'host/first:λ' > "$first_file"
    test "$(/usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" "$later_file")" = 'suffix|second λ'
    test "$(/usr/bin/env -i PATH= "$scratch/map-repeated" "$first_file" "$later_file")" = 'missing:second λ'
    : > "$later_file"
    test "$(/usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" "$later_file")" = 'empty|'
    test "$(/usr/bin/env -i PATH= "$scratch/map-repeated" "$first_file" "$later_file")" = 'missing:'

    status=0
    /usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" "$scratch/missing-later" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'No such file or directory (os error 2)\n' | cmp - "$scratch/error"
    status=0
    /usr/bin/env -i PATH= "$scratch/restored-two-files" "$first_file" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'index or key is out of range\n' | cmp - "$scratch/error"
fi

if [ "$host" = linux ]; then
    cat > "$scratch/dynamic-file-argument.pleb" <<'PLEB'
import std/io
import std/process

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    far := args.len() > 2 && args[0] == "high"
    position := if far { args.len() + 1 } else { args.len() - 2 }
    content, read_error := io::read_file(args[position].clone())
    if read_error != noerr { return read_error }
    return io::print(content)
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/dynamic-file-argument.pleb" \
        "$scratch/dynamic-file-argument"
    verify_native_image "$scratch/dynamic-file-argument"

    dynamic_read_error() {
        expected=$1
        shift
        status=0
        /usr/bin/env -i PATH= "$scratch/dynamic-file-argument" "$@" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf '%s\n' "$expected" | cmp - "$scratch/error"
    }

    printf 'λ\000tail' > "$scratch/dynamic-file-input"
    /usr/bin/env -i PATH= "$scratch/dynamic-file-argument" "$scratch/dynamic-file-input" end \
        > "$scratch/out" 2> "$scratch/error"
    printf 'λ\000tail\n' | cmp - "$scratch/out"
    test ! -s "$scratch/error"
    /usr/bin/env -i PATH= "$scratch/dynamic-file-argument" normal "$scratch/dynamic-file-input" end \
        > "$scratch/out" 2> "$scratch/error"
    printf 'λ\000tail\n' | cmp - "$scratch/out"
    test ! -s "$scratch/error"

    printf '\377' > "$scratch/dynamic-file-invalid"
    ln -s dynamic-file-cycle "$scratch/dynamic-file-cycle"
    dynamic_read_error 'index is negative or out of range'
    dynamic_read_error 'index is negative or out of range' "$scratch/dynamic-file-input"
    dynamic_read_error 'index or key is out of range' high "$scratch/dynamic-file-input" end
    dynamic_read_error 'argument is not valid UTF-8' "$(printf '\377')" end
    dynamic_read_error 'stream did not contain valid UTF-8' "$scratch/dynamic-file-invalid" end
    dynamic_read_error 'No such file or directory (os error 2)' "$scratch/absent-dynamic-file" end
    dynamic_read_error 'Is a directory (os error 21)' "$scratch" end
    dynamic_read_error 'Too many levels of symbolic links (os error 40)' "$scratch/dynamic-file-cycle" end
fi

if [ "$host" = linux ]; then
    cat > "$scratch/guarded-lazy-record.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func rows(source: str) list<(str, str)> {
    items: list<(str, str)>
    bytes := source.bytes()
    for index := 0; index < bytes.len(); index = index + 1 {
        if lexer::at(&bytes, index.clone()) == 0x3a {
            items.push((source.slice(0, index.clone()), source.slice(index + 1, source.len() + 20)))
        }
    }
    return items
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    empty: list<(str, str)>
    inputs := if args.len() == 1 { rows(source.clone()) } else { empty }
    present := false
    prefix := false
    suffix := false
    for index := 0; index < source.len(); index = index + 1 {
        if index >= inputs.len() { break }
        row := inputs[index].clone()
        present = true
        prefix = row.0.starts_with("std/")
        suffix = row.1.ends_with("λ")
        break
    }
    if present {
        if prefix && suffix { return io::print("both") }
        if prefix { return io::print("prefix") }
        if suffix { return io::print("suffix") }
        return io::print("neither")
    }
    return io::print("empty")
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-lazy-record.pleb" \
        "$scratch/guarded-lazy-record" -l "$root/compiler"
    verify_native_image "$scratch/guarded-lazy-record"
    printf 'std/first:λ' > "$scratch/guarded-lazy-input"
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-lazy-record" \
        "$scratch/guarded-lazy-input" skip)" = empty
    status=0
    /usr/bin/env -i PATH= "$scratch/guarded-lazy-record" "$scratch/guarded-lazy-input" \
        > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    printf 'string slice is outside UTF-8 boundaries\n' | cmp - "$scratch/error"

    sed 's/source.len() + 20/source.len()/' "$scratch/guarded-lazy-record.pleb" \
        > "$scratch/guarded-safe-record.pleb"
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/guarded-safe-record.pleb" \
        "$scratch/guarded-safe-record" -l "$root/compiler"
    verify_native_image "$scratch/guarded-safe-record"
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-safe-record" "$scratch/guarded-lazy-input")" = both
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-safe-record" "$scratch/guarded-lazy-input" skip)" = empty
    : > "$scratch/guarded-lazy-input"
    test "$(/usr/bin/env -i PATH= "$scratch/guarded-safe-record" "$scratch/guarded-lazy-input")" = empty
fi

if [ "$host" = linux ]; then
    cat > "$scratch/declaration-collector.pleb" <<'PLEB'
import std/io
import std/process
import lexer
import signatures

type Node = (str, str, int, int, list<int>)

func synthetic_program(source: str) (list<Node>, list<int>) {
    nodes: list<Node>
    roots: list<int>
    bytes := source.bytes()
    for offset := 0; offset < bytes.len(); offset = offset + 1 {
        octet := lexer::at(&bytes, offset.clone())
        if octet == 0x61 || octet == 0x62 || octet == 0x63 {
            roots.push(nodes.len())
            if octet == 0x61 {
                nodes.push(("function", "alpha", offset.clone(), offset + 1, []))
            } else if octet == 0x62 {
                nodes.push(("alias", "beta", offset.clone(), offset.clone() + 1, [offset.clone()]))
            } else {
                nodes.push(("struct", "gamma", offset.clone(), offset + 1, []))
            }
        }
    }
    return nodes, roots
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    input, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    nodes, roots := synthetic_program(input)
    aliases, declared, declarations_error := signatures::collect_declarations(&nodes, &roots)
    if declarations_error != noerr { return declarations_error }
    alias := aliases.get("beta")
    if alias.is_some {
        if declared.get("gamma").is_some { return io::print("both:" + alias.value.to_str()) }
        return io::print("alias:" + alias.value.to_str())
    }
    if declared.get("gamma").is_some { return io::print("declared") }
    return io::print("neither")
}
PLEB

    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/declaration-collector.pleb" \
        "$scratch/declaration-collector" -l "$root/compiler"
    verify_native_image "$scratch/declaration-collector"
    collector="$scratch/declaration-collector"
    declaration_input="$scratch/declaration-input"
    : > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = neither
    printf 'b' > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = 'alias:0'
    printf 'c' > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = declared
    printf 'abc' > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = 'both:1'
    printf 'cab' > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = 'both:2'
    printf '\000abc' > "$declaration_input"
    test "$(/usr/bin/env -i PATH= "$collector" "$declaration_input")" = 'both:2'

    declaration_error() {
        status=0
        /usr/bin/env -i PATH= "$collector" "$declaration_input" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf '%s\n' "$1" | cmp - "$scratch/error"
    }

    printf 'aba' > "$declaration_input"
    declaration_error 'E002 duplicate declaration alpha'
    printf 'bcabc' > "$declaration_input"
    declaration_error 'E002 duplicate declaration beta'
    printf '\377' > "$declaration_input"
    declaration_error 'stream did not contain valid UTF-8'

    for member in text offset; do
        probe="$scratch/arena-$member"
        sed -e 's/import signatures/import arena/' \
            -e '/^    aliases, declared, .* :=/,$d' \
            "$scratch/declaration-collector.pleb" > "$probe.pleb"
        printf '    selected := arena::get(&nodes, args.len() - 2)\n' >> "$probe.pleb"
        if [ "$member" = text ]; then
            printf '    return io::print(selected.1)\n}\n' >> "$probe.pleb"
            expected=beta
        else
            printf '    return io::print(selected.2.to_str())\n}\n' >> "$probe.pleb"
            expected=1
        fi
        /usr/bin/env -i PATH= "$compiler" "$target" "$probe.pleb" "$probe" -l "$root/compiler"
        verify_native_image "$probe"
        printf 'abc' > "$declaration_input"
        test "$(/usr/bin/env -i PATH= "$probe" "$declaration_input" one two)" = "$expected"
        status=0
        /usr/bin/env -i PATH= "$probe" "$declaration_input" > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index is negative or out of range\n' | cmp - "$scratch/error"
        status=0
        /usr/bin/env -i PATH= "$probe" "$declaration_input" one two three four > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq 1
        test ! -s "$scratch/out"
        printf 'index or key is out of range\n' | cmp - "$scratch/error"
    done
fi

if [ "$host" = linux ]; then
    manifest_project="$scratch/manifest-project"
    manifest="$manifest_project/app/pleb.toml"
    mkdir -p "$manifest_project/app" "$manifest_project/λ=dep"
    cat > "$manifest_project/app/main.pleb" <<'PLEB'
import std/io
import example

func main() err { return io::print(example::text()) }
PLEB
    printf 'func text() str { return "manifest dependency λ" }\n' > "$manifest_project/λ=dep/lib.pleb"

    for layout in inline table; do
        {
            printf '%s\n' '# Ignore this invalid escape outside the quoted path: "poison\q"'
            printf '[package]\nname = "application"\n'
            if [ "$layout" = inline ]; then
                printf '[deps]\n%s\n' 'example =   { path = "../λ=dep" }  # "trailer\q"'
            else
                printf '[deps.example]\n%s\n' 'path   =   "../λ=dep"  # "trailer\q"'
            fi
        } > "$manifest"
        /usr/bin/env -i PATH= "$compiler" "$target" "$manifest_project/app/main.pleb" \
            "$manifest_project/$layout"
        verify_native_image "$manifest_project/$layout"
        /usr/bin/env -i PATH= "$manifest_project/$layout" > "$scratch/out" 2> "$scratch/error"
        printf 'manifest dependency λ\n' | cmp - "$scratch/out"
        test ! -s "$scratch/error"
    done
    cmp "$manifest_project/inline" "$manifest_project/table"

    manifest_source="$manifest_project/λ=dep/lib.pleb"
    manifest_output="$manifest_project/source-alias"
    ln -s 'λ=dep/lib.pleb' "$manifest_output"
    sha256sum "$manifest_source" > "$scratch/manifest-source.sha256"
    status=0
    /usr/bin/env -i PATH= "$compiler" "$target" "$manifest_project/app/main.pleb" \
        "$manifest_output" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -s "$scratch/out"
    grep -Fq 'would replace source file' "$scratch/error"
    test -L "$manifest_output"
    sha256sum --status -c "$scratch/manifest-source.sha256"

    printf '[deps]\n%s\n' 'example = { path = "../bad\q" }' > "$manifest"
    status=0
    /usr/bin/env -i PATH= "$compiler" "$target" "$manifest_project/app/main.pleb" \
        "$manifest_project/rejected" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" -eq 1
    test ! -e "$manifest_project/rejected"
    test ! -s "$scratch/out"
    printf '%s: unsupported escape in a manifest path or name\n' "$manifest" | cmp - "$scratch/error"
fi

if [ "$host" = linux ]; then

    cat > "$scratch/repeated-error-guard.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func inspect(source: str, enabled: bool) err {
    bytes := source.bytes()
    cursor := 0
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 {
            detail := if enabled { source.slice(1, 3) } else { "skip" }
            return error("%s", detail.clone() + detail.clone() + detail.clone() + detail.clone() +
                    detail.clone() + detail.clone() + detail.clone() + detail)
        }
        cursor = cursor + 1
    }
    return noerr
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return inspect(source, args.len() > 1)
}
PLEB

    cat > "$scratch/repeated-string-guard.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func inspect(source: str, enabled: bool) str {
    bytes := source.bytes()
    cursor := 0
    result := "none"
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 {
            detail := if enabled { source.slice(1, 3) } else { "skip" }
            result = detail.clone() + detail.clone() + detail.clone() + detail.clone() +
                    detail.clone() + detail.clone() + detail.clone() + detail
        }
        cursor = cursor + 1
    }
    return result
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    return io::print(inspect(source, args.len() > 1))
}
PLEB


    cat > "$scratch/repeated-map-key.pleb" <<'PLEB'
import std/io
import std/process
import lexer

func inspect(source: str, enabled: bool) map<str, str> {
    bytes := source.bytes()
    cursor := 0
    result: map<str, str>
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 {
            detail := if enabled { source.slice(1, 3) } else { "skip" }
            key := detail.clone() + detail.clone() + detail.clone() + detail.clone() +
                    detail.clone() + detail.clone() + detail.clone() + detail
            result.put(key, "found")
        }
        cursor = cursor + 1
    }
    return result
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    result := inspect(source, args.len() > 1)
    found := result.get("abababababababab").is_some || result.get("skipskipskipskipskipskipskipskip").is_some ||
            result.get("éééééééé").is_some
    return io::print(if found { "present" } else { "absent" })
}
PLEB

    cat > "$scratch/repeated-view-guard.pleb" <<'PLEB'
import lexer
import std/io
import std/process

func inspect(view: str) bool {
    bytes := view.bytes()
    cursor := 0
    found := false
    for cursor < bytes.len() {
        if lexer::at(&bytes, cursor.clone()) == 0x23 { found = true }
        cursor = cursor + 1
    }
    return found
}

func main() err {
    args, problem := process::args()
    if problem != noerr { return problem }
    source, read_error := io::read_file(args[0].clone())
    if read_error != noerr { return read_error }
    unit := if args.len() > 1 { 1 } else { 0 }
    offset := unit.clone() + unit.clone() + unit.clone() + unit
    view := source.slice(offset.clone(), offset + 2)
    return io::print(if inspect(view) { "found" } else { "absent" })
}
PLEB

    # The size limits that used to follow these builds guarded against the
    # partial evaluator expanding output arms. Every per-function build embeds
    # the Pleb runtime (about 200 KB), so they no longer apply.
    for fixture in repeated-error-guard repeated-string-guard repeated-map-key repeated-view-guard; do
        program="$scratch/$fixture"
        /usr/bin/env -i PATH= "$compiler" "$target" "$program.pleb" "$program" -l "$root/compiler"
        verify_native_image "$program"
    done

    check_framed_guard() {
        program=$1
        expected_status=$2
        expected_out=$3
        expected_error=$4
        shift 4
        status=0
        /usr/bin/env -i PATH= "$program" "$scratch/framed-guard-input" "$@" \
            > "$scratch/out" 2> "$scratch/error" || status=$?
        test "$status" -eq "$expected_status"
        if [ -n "$expected_out" ]; then
            printf '%s\n' "$expected_out" | cmp - "$scratch/out"
        else
            test ! -s "$scratch/out"
        fi
        if [ -n "$expected_error" ]; then
            printf '%s\n' "$expected_error" | cmp - "$scratch/error"
        else
            test ! -s "$scratch/error"
        fi
    }

    error_program="$scratch/repeated-error-guard"
    string_program="$scratch/repeated-string-guard"
    printf '%s' 'xé#' > "$scratch/framed-guard-input"
    check_framed_guard "$error_program" 1 '' 'éééééééé' enable
    check_framed_guard "$string_program" 0 'éééééééé' '' enable
    printf '%s' 'éa#' > "$scratch/framed-guard-input"
    check_framed_guard "$error_program" 1 '' 'skipskipskipskipskipskipskipskip'
    check_framed_guard "$string_program" 0 'skipskipskipskipskipskipskipskip' ''
    check_framed_guard "$error_program" 1 '' 'string slice is outside UTF-8 boundaries' enable
    check_framed_guard "$string_program" 1 '' 'string slice is outside UTF-8 boundaries' enable
    : > "$scratch/framed-guard-input"
    check_framed_guard "$error_program" 0 '' '' enable
    check_framed_guard "$string_program" 0 'none' '' enable

    map_program="$scratch/repeated-map-key"
    printf '%s' 'Xab###' > "$scratch/framed-guard-input"
    check_framed_guard "$map_program" 0 'present' '' enable
    printf '%s' 'éa#' > "$scratch/framed-guard-input"
    check_framed_guard "$map_program" 0 'present' ''
    check_framed_guard "$map_program" 1 '' 'string slice is outside UTF-8 boundaries' enable

    view_program="$scratch/repeated-view-guard"
    printf '%s' 'aaXX#b' > "$scratch/framed-guard-input"
    check_framed_guard "$view_program" 0 'absent' ''
    check_framed_guard "$view_program" 0 'found' '' enable
    printf '%s' '#aXXbb' > "$scratch/framed-guard-input"
    check_framed_guard "$view_program" 0 'found' ''
    check_framed_guard "$view_program" 0 'absent' '' enable
    printf '%s' '#a' > "$scratch/framed-guard-input"
    check_framed_guard "$view_program" 0 'found' ''
    check_framed_guard "$view_program" 1 '' 'string slice is outside UTF-8 boundaries' enable
fi

if [ "$host" = linux ]; then
    cat > "$scratch/encoded-field.pleb" <<'PLEB'
import binary
import std/io
import std/process
func main() err {
    args, issue := process::args()
    if issue != noerr { return issue }
    payload: list<byte> = if args[args.len() - 1] == "wide" { [0x41,0x42,0x43] } else { [0x44] }
    bytes, problem := binary::little_endian([(254 + payload.len(), 2)])
    if problem != noerr { return problem }
    return io::create_executable(args[0], bytes)
}
PLEB
    /usr/bin/env -i PATH= "$compiler" "$target" "$scratch/encoded-field.pleb" "$scratch/encoded-field" -l "$root/compiler"
    verify_native_image "$scratch/encoded-field"
    /usr/bin/env -i PATH= "$scratch/encoded-field" "$scratch/encoded-narrow" narrow
    /usr/bin/env -i PATH= "$scratch/encoded-field" "$scratch/encoded-wide" wide
    printf '\377\000' | cmp - "$scratch/encoded-narrow"
    printf '\001\001' | cmp - "$scratch/encoded-wide"
    status=0
    /usr/bin/env -i PATH= "$scratch/encoded-field" > "$scratch/out" 2> "$scratch/error" || status=$?
    test "$status" = 1
    test ! -s "$scratch/out"
    printf 'index is negative or out of range\n' | cmp - "$scratch/error"
fi

if [ "$host" = linux ]; then
# A tuple selector names a slot by its index, so ".00" is the same place as
# ".0". The seed before b3a81b3 keyed places by spelling and accepted two
# live &mut borrows of one slot here (S1); the checker must reject them.
cat > "$scratch/selector-alias.pleb" <<'PLEB'
func touch(x: &mut int, y: &mut int) {}

func main() err {
    pair := (1, 2)
    touch(&mut pair.0, &mut pair.00)
    return noerr
}
PLEB
reject_check selector-alias E031

# A reference moved inside a loop has loans on the loop's entry edge and none
# on its back edge. The join check in merge rejects that holder (E033), but
# only after the pass ends, so the seed's diagnostic still comes first.
cat > "$scratch/loop-moved-reference.pleb" <<'PLEB'
func take(x: &mut int) {}

func main() err {
    a := 1
    r := &mut a
    for i := 0; i < 2; i = i + 1 {
        s := r
        take(s)
    }
    return noerr
}
PLEB
reject_check loop-moved-reference E038

# A borrow path past 16 selectors used to widen to the root, and a later
# projection then narrowed it to the wrong field: r3 reaches x.0...0.1 but its
# loan named x.1, so s := &mut x.0 aliased it unnoticed. The cap now keeps the
# first 16 selectors, an ancestor of the real place.
cat > "$scratch/capped-path-alias.pleb" <<'PLEB'
func take_int(a: &mut int) {}

func take_tuple(b: &mut (((((((((((((((((((int, int), int), int), int), int), int), int), int), int), int), int), int), int), int), int), int), int), int), int)) {}

func main() err {
    x := ((((((((((((((((((((1, 2), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0)
    r := &mut x.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0
    r2 := &mut r.0
    r3 := &mut r2.1
    s := &mut x.0
    take_tuple(s)
    take_int(r3)
    return noerr
}
PLEB
reject_check capped-path-alias E031

# A temporary base runs before its index, so give(x) moves x before x[1]
# reads it. The graph used to put the index first and accepted the read.
cat > "$scratch/temporary-base-order.pleb" <<'PLEB'
func give(x: list<int>) list<int> {
    return x
}

func main() err {
    x: list<int>
    x.push(1)
    x.push(0)
    y := give(x)[x[1]]
    return noerr
}
PLEB
reject_check temporary-base-order E038

# The kernel reduces a law's goal in the environment of the current case
# branch, so a constructor field named like a constant replaced that
# constant in the goal. This false law (b = box(5) gives 5 == 0) was accepted
# (S2); a field may no longer shadow a constant.
cat > "$scratch/case-binder-constant.pleb" <<'PLEB'
const k = 0
choice Box { box(int), }
func unbox(b: Box) int {
    return case b { box(v) => v, }
}
law bad {
    for b: Box: unbox(b) == k
}
proof {
    cases b {
        case box(k) { done }
    }
}
func main() err { return noerr }
PLEB
reject_check case-binder-constant E206

# A law binder's sort is walked to check every type in it is in the proof
# fragment. The walk once revisited a choice on every path to it, so a choice
# nested 22 deep with two fields each took about four million steps, and the
# walk's step budget ended before it reached the `map` field, accepting the
# law (S3). Finished choices are now skipped, and an unfinished walk is E203.
cat > "$scratch/deep-sort-field.pleb" <<'PLEB'
choice Top { top(D0, map<int, int>), }
choice D0 { d0(D1, D1), }
choice D1 { d1(D2, D2), }
choice D2 { d2(D3, D3), }
choice D3 { d3(D4, D4), }
choice D4 { d4(D5, D5), }
choice D5 { d5(D6, D6), }
choice D6 { d6(D7, D7), }
choice D7 { d7(D8, D8), }
choice D8 { d8(D9, D9), }
choice D9 { d9(D10, D10), }
choice D10 { d10(D11, D11), }
choice D11 { d11(D12, D12), }
choice D12 { d12(D13, D13), }
choice D13 { d13(D14, D14), }
choice D14 { d14(D15, D15), }
choice D15 { d15(D16, D16), }
choice D16 { d16(D17, D17), }
choice D17 { d17(D18, D18), }
choice D18 { d18(D19, D19), }
choice D19 { d19(D20, D20), }
choice D20 { d20(D21, D21), }
choice D21 { d21(D22, D22), }
choice D22 { leaf(int), }
func f(t: Top) bool { return true }
law trivial {
    for t: Top: f(t)
}
proof { done }
func main() err { return noerr }
PLEB
reject_check deep-sort-field E208

# A place's index keys run before its first step. Each step makes the object
# it enters unique and keeps a pointer into it, so a key evaluated between
# steps could share that object again (here through keep), and the next step
# then wrote into storage the copy in y also held.
cat > "$scratch/place-key-shares.pleb" <<'PLEB'
import std/io

struct Pair {
    a: list<int>,
    b: int,
}

struct Keep {
    v: list<list<int>>,
    w: Pair,
}

func keep(y: &mut Keep, x: list<list<int>>) int {
    y.v = x
    return 0
}

func keep_pair(y: &mut Keep, x: Pair) int {
    y.w = x
    return 0
}

func main() err {
    x: list<list<int>>
    inner: list<int>
    inner.push(1)
    x.push(inner)
    p: Pair
    p.a.push(1)
    y: Keep
    x[0][keep(&mut y, x.clone())] = 5
    p.a[keep_pair(&mut y, p.clone())] = 5
    return io::print(y.v[0][0].to_str() + y.w.a[0].to_str() + " " + x[0][0].to_str() + p.a[0].to_str())
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/place-key-shares.pleb" "$scratch/place-key-shares"
verify_native_image "$scratch/place-key-shares"
test "$(/usr/bin/env -i PATH= "$scratch/place-key-shares")" = "11 55"

# A call with several results used as one value is a tuple. The lowering
# passed the first result's slot as if it held the tuple, and the program
# read an int as an object pointer.
cat > "$scratch/multi-result-argument.pleb" <<'PLEB'
import std/io

func two() (int, str) {
    return 7, "seven"
}

func main() err {
    l: list<(int, str)>
    l.push(two())
    n, s := l[0]
    return io::print(n.to_str() + " " + s)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/multi-result-argument.pleb" "$scratch/multi-result-argument"
verify_native_image "$scratch/multi-result-argument"
test "$(/usr/bin/env -i PATH= "$scratch/multi-result-argument")" = "7 seven"

# An anonymous function is parsed with node numbers that do not begin at 0.
# The end of an else-if chain in an expression took them for places in the
# list of nodes, and the compiler stopped with an index out of range.
cat > "$scratch/anonymous-else-if.pleb" <<'PLEB'
import std/io

func apply(f: func(int) str, x: int) str { return f(x) }

func main() err {
    out := ""
    for i := 0; i < 4; i = i + 1 {
        out = out + apply(func(x: int) str {
            name := if x == 0 { "a" } else if x == 1 { "b" } else if x == 2 { "c" } else { "d" }
            return name
        }, i.clone())
    }
    return io::print(out)
}
PLEB
/usr/bin/env -i PATH= "$compiler" "$target" "$scratch/anonymous-else-if.pleb" "$scratch/anonymous-else-if"
verify_native_image "$scratch/anonymous-else-if"
test "$(/usr/bin/env -i PATH= "$scratch/anonymous-else-if")" = "abcd"
fi

printf 'Native loops, scans, runtime lists, and executable installation passed for %s\n' "$target"
