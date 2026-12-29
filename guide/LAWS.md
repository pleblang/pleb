# Laws

Unit tests check the specific inputs you write down. A `law` states a rule that holds for *every* possible input and is checked at compile time with zero runtime overhead.

Everyday laws need no proof syntax — write them next to your functions and run `pleb test`.

## Writing laws: quickstart

Save two one-line laws — **sorting idempotence** (sorting twice equals sorting once) and a **commutative law** (`max_int` returns the same result regardless of argument order) — as `laws_demo.pleb`:

```pleb
law sort_is_idempotent(xs: list<int>) {
    xs.sorted_ints().sorted_ints() == xs.sorted_ints()
}

func max_int(a: int, b: int) int {
    if a >= b { return a }
    return b
}

law max_int_commutes(a: int, b: int) {
    max_int(a, b) == max_int(b, a)
}

func test_max_int() err {
    if max_int(3, 7) != 7 { return error("expected 7") }
    if max_int(-2, -5) != -2 { return error("expected -2") }
    return noerr
}
```

Run `pleb test laws_demo.pleb`:

```text
PROVED  sort_is_idempotent
PROVED  max_int_commutes
PASS  test_max_int
2 laws proved, 1 passed, 0 failed
```

`PROVED` means each rule holds for *every* `list<int>` and *every* pair of integers `(a, b)` with zero runtime cost. If you break `max_int` (for example, changing `if a >= b` to `if a > 0`), `pleb test` rejects `max_int_commutes` before the program runs:

```text
laws_demo.pleb:10:1: error E204: law max_int_commutes has no proof (and could not be closed automatically)
   |
10 | law max_int_commutes(a: int, b: int) {
   | ^^^
   = add a proof block following this law
```

## More examples

### Bounds and idempotence

Percentage clamping should stay within `0..100`, and clamping twice should do nothing extra:

```pleb
func clamp_percent(p: int) int {
    if p < 0 { return 0 }
    if p > 100 { return 100 }
    return p
}

law clamp_percent_in_range(p: int) {
    clamp_percent(p) >= 0 && clamp_percent(p) <= 100
}

law clamp_percent_idempotent(p: int) {
    clamp_percent(clamp_percent(p)) == clamp_percent(p)
}
```

Configurable bounds work the same way — here, clamping a request timeout between `min_ms` and `max_ms`:

```pleb
func clamp_timeout(ms: int, min_ms: int, max_ms: int) int {
    if min_ms > max_ms { return min_ms }
    if ms < min_ms { return min_ms }
    if ms > max_ms { return max_ms }
    return ms
}

law timeout_stays_in_bounds(ms: int, min_ms: int, max_ms: int) {
    if min_ms <= max_ms {
        clamp_timeout(ms, min_ms, max_ms) >= min_ms && clamp_timeout(ms, min_ms, max_ms) <= max_ms
    } else {
        true
    }
}
```

### Permissions (RBAC)

Express access rules directly against your `choice` type so a future role or permission edit cannot silently widen access:

```pleb
choice Role {
    viewer,
    editor,
    admin,
}

func can_read(r: Role) bool {
    return case r {
        viewer => true,
        editor => true,
        admin => true,
    }
}

func can_delete(r: Role) bool {
    return case r {
        viewer => false,
        editor => false,
        admin => true,
    }
}

law only_admins_delete(r: Role) {
    if can_delete(r) { r == Role.admin } else { true }
}

law delete_implies_read(r: Role) {
    if can_delete(r) { can_read(r) } else { true }
}
```

### State machines

Lock down invalid transitions — for example, once an order ships, cancelling leaves it shipped:

```pleb
choice OrderState {
    pending,
    paid,
    shipped,
    cancelled,
}

func cancel_order(s: OrderState) OrderState {
    return case s {
        pending => OrderState.cancelled,
        paid => OrderState.cancelled,
        shipped => OrderState.shipped,
        cancelled => OrderState.cancelled,
    }
}

law shipped_cannot_be_cancelled(s: OrderState) {
    if s == OrderState.shipped { cancel_order(s) == OrderState.shipped } else { true }
}
```

### Rate limiting and admission control

Verify that refilling a token bucket never exceeds capacity and ignores negative refill amounts:

```pleb
func refill(tokens: int, added: int, cap: int) int {
    if cap < 1 { return 0 }
    if added < 0 { return tokens }
    if tokens + added > cap { return cap }
    return tokens + added
}

law refill_respects_cap(tokens: int, added: int, cap: int) {
    if cap >= 1 && tokens <= cap { refill(tokens, added, cap) <= cap } else { true }
}

law refill_ignores_negative_add(tokens: int, added: int, cap: int) {
    if cap >= 1 && added < 0 { refill(tokens, added, cap) == tokens } else { true }
}
```

Check admission gates against full queues and zero limits:

```pleb
func can_accept(active: int, limit: int) bool {
    if limit < 1 { return false }
    if active < 0 { return false }
    return active < limit
}

law never_accept_when_full(active: int, limit: int) {
    if active >= limit { !can_accept(active, limit) } else { true }
}

law never_accept_zero_limit(active: int) {
    !can_accept(active, 0)
}
```

### HTTP routes and status codes

Keep route tables, status codes, and write classification consistent across every variant:

```pleb
choice Route {
    health,
    list_users,
    create_user,
    not_found,
}

func status_code(r: Route) int {
    return case r {
        health => 200,
        list_users => 200,
        create_user => 201,
        not_found => 404,
    }
}

func is_write(r: Route) bool {
    return case r {
        create_user => true,
        health => false,
        list_users => false,
        not_found => false,
    }
}

law status_codes_valid(r: Route) {
    status_code(r) >= 200 && status_code(r) < 500
}

law writes_return_created(r: Route) {
    if is_write(r) { status_code(r) == 201 } else { true }
}
```

### Plan entitlements

Ensure every billing plan has positive seat capacity and gated features require the right tier:

```pleb
choice Plan {
    free,
    pro,
    enterprise,
}

func max_seats(p: Plan) int {
    return case p {
        free => 3,
        pro => 25,
        enterprise => 500,
    }
}

func allows_sso(p: Plan) bool {
    return case p {
        free => false,
        pro => false,
        enterprise => true,
    }
}

law every_plan_has_seats(p: Plan) {
    max_seats(p) >= 1
}

law sso_requires_enterprise(p: Plan) {
    if allows_sso(p) { p == Plan.enterprise } else { true }
}
```

### Safe division guards

Confirm fallback behavior when dividing by zero or negative counts:

```pleb
func avg_or_zero(total: int, count: int) int {
    if count <= 0 { return 0 }
    return total / count
}

law avg_zero_when_empty(total: int) {
    avg_or_zero(total, 0) == 0
}
```

## Laws vs. `func test_*`

Laws cover the **pure, loop-free** core of a module so checking stays fast and always terminates:

| Good fit for `law` | Good fit for `func test_*` |
|---|---|
| Pure functions without `for` loops | Functions with `for` loops (`E209`) |
| `int`, `bool`, `str`, `list<T>`, `opt<T>`, tuples, `choice`, `struct` | `map<K, V>` (`E208`), `float`, channels, threads |
| Bounds, permissions, state transitions, rate limits, route tables | Sockets, files, timers, crypto byte vectors, integration tests |

In practice, keep decision logic (clamping, permissions, validation, routing) in small pure helper functions with `law` checks beside them, and test the loop-heavy or I/O shell with `func test_*`.

## Laws vs. property-based testing

Property-based and seeded tests generate random inputs and run your code against a finite sample at test time. They work on any function, including loops and I/O, but rare edge cases can slip past a sample and results can depend on the seed.

A Pleb `law` is not sampled or executed at runtime: the compiler checks the rule symbolically across *all* inputs (every integer, every list, every `choice` variant) at compile time, deterministically, with no generators or seeds. The trade-off is scope — laws only cover pure, loop-free functions, while loops, `map`, and I/O stay in `func test_*`.

## Two-tier verification: `law` (`PROVED`) vs. `check law` & `invariant` (`ENFORCED`)

Pleb keeps its trust boundary strict:

- **Tier 1 (`law` -> `PROVED`)**: Compile-time, loop-free proofs replayed in **Lean `4.34.0`**. Rejects `float`/`map` (`E208`) and `for`-loop callees (`E209`).
- **Tier 2 (`check law` & loop `invariant { ... }` -> `ENFORCED`)**: Executed deterministically on Pleb's IR VM (`pleb run --vm`, `pleb build --vm`, `pleb test --vm --seed S --cases N`). Supports `for` loops, IEEE-754 `float` (including edge cases `-0.0`, `+0.0`, `NaN`, `±Inf`, subnormals, large values), and insertion-ordered `map`s. Never labeled `PROVED` and never emits a Lean certificate.

```pleb
import std/math

func safe_clamp(x: float) float {
    if !math::is_finite(x.clone()) { return 0.0 }
    return math::clamp(x, -1.0, 1.0)
}

func sum_bounded(n: int) int {
    acc := 0
    for i := 0; i < n; i = i + 1 {
        invariant { i >= 0 && acc >= 0 }
        acc = acc + i
    }
    return acc
}

check law safe_clamp_bounds(x: float) {
    math::is_finite(safe_clamp(x.clone())) && math::abs(safe_clamp(x)) <= 1.0
}
```

## When the compiler asks for a proof

For most bounds, branch, and `choice` rules like the ones above, you never need to write a proof. If you write a law that needs structural induction over a `list<T>`, lemma reuse, or a manual case split, the compiler reports `E204` and you can opt into explicit proof steps or certificate replay — see [Proofs](PROOFS.md).
